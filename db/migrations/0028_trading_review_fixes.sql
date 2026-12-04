-- Capture the stock session when a market order is placed. Checking the
-- clock at fill time would confuse the next session with the placement session.
ALTER TABLE public.orders
  ADD COLUMN stock_open_at_placement boolean,
  ADD COLUMN stock_next_open timestamptz;

-- Existing stock orders lack a placement clock. Prefer a subsequent trade.
UPDATE public.orders o SET stock_open_at_placement = false
FROM public.instruments i
WHERE i.id = o.instrument_id AND i.kind <> 'crypto'
  AND o.status = 'open' AND o.type = 'market';

CREATE FUNCTION internal.capture_order_session() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  c market_clock;
BEGIN
  IF NEW.type = 'market' AND EXISTS (
    SELECT 1 FROM instruments WHERE id = NEW.instrument_id AND kind <> 'crypto'
  ) THEN
    SELECT * INTO c FROM market_clock;
    IF FOUND THEN
      NEW.stock_open_at_placement := c.is_open AND c.next_close > NEW.placed_at;
      IF NEW.stock_open_at_placement IS NOT TRUE THEN
        NEW.stock_open_at_placement := false;
        IF c.next_open > NEW.placed_at THEN
          NEW.stock_next_open := c.next_open;
        END IF;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER order_session_at_placement BEFORE INSERT ON public.orders
FOR EACH ROW EXECUTE FUNCTION internal.capture_order_session();

CREATE OR REPLACE FUNCTION internal.fill_price(o public.orders) RETURNS TABLE (price numeric, price_time timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
#variable_conflict use_column
DECLARE
  v_feed text;
  w timestamptz;
  t record;
BEGIN
  IF o.type = 'market' THEN
    SELECT i.feed INTO v_feed FROM instruments i WHERE i.id = o.instrument_id;
    SELECT fw.through INTO w FROM feed_watermarks fw WHERE fw.feed = v_feed;
    IF w IS NULL OR w < o.placed_at THEN
      RETURN;
    END IF;
    SELECT tk.price AS p, tk.trade_time AS tt INTO t FROM ticks tk
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time <= o.placed_at
    ORDER BY tk.trade_time DESC, tk.id DESC LIMIT 1;
    IF o.stock_open_at_placement IS DISTINCT FROM false AND FOUND AND o.placed_at - t.tt <= interval '15 seconds' THEN
      price := t.p; price_time := t.tt;
      RETURN NEXT;
      RETURN;
    END IF;
    SELECT tk.price AS p, tk.trade_time AS tt INTO t FROM ticks tk
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time > o.placed_at
      AND (o.stock_next_open IS NULL OR tk.trade_time >= o.stock_next_open)
    ORDER BY tk.trade_time, tk.id LIMIT 1;
  ELSIF o.type = 'limit' THEN
    SELECT tk.price AS p, tk.trade_time AS tt INTO t FROM ticks tk
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time > o.placed_at
      AND CASE WHEN o.side IN ('buy', 'cover') THEN tk.price <= o.limit_price ELSE tk.price >= o.limit_price END
    ORDER BY tk.trade_time, tk.id LIMIT 1;
  ELSE
    SELECT tk.price AS p, tk.trade_time AS tt INTO t FROM ticks tk
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time > o.placed_at
      AND CASE WHEN o.side IN ('buy', 'cover') THEN tk.price >= o.stop_price ELSE tk.price <= o.stop_price END
    ORDER BY tk.trade_time, tk.id LIMIT 1;
  END IF;
  IF FOUND THEN
    price := t.p; price_time := t.tt;
    RETURN NEXT;
  END IF;
END $$;

-- Current family permissions for both event routing and live prices.
CREATE FUNCTION service.realtime_memberships(p_user_id text)
RETURNS TABLE (membership_id uuid, family_id uuid, role public.member_role, stocks_enabled boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT m.id, m.family_id, m.role, f.stocks_enabled
  FROM memberships m JOIN families f ON f.id = m.family_id
  WHERE m.user_id = p_user_id AND m.status = 'active'
$$;
GRANT EXECUTE ON FUNCTION service.realtime_memberships(text) TO kinomy_service;

CREATE FUNCTION internal.notify_realtime_access() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $$
DECLARE
  family uuid;
BEGIN
  IF TG_TABLE_NAME = 'families' THEN
    family := NEW.id;
  ELSIF TG_OP = 'DELETE' THEN
    family := OLD.family_id;
  ELSE
    family := NEW.family_id;
    IF TG_OP = 'UPDATE' AND OLD.family_id <> family THEN
      PERFORM pg_notify('kinomy_events', jsonb_build_object('type', 'realtime_access', 'family_id', OLD.family_id)::text);
    END IF;
  END IF;
  PERFORM pg_notify('kinomy_events', jsonb_build_object('type', 'realtime_access', 'family_id', family)::text);
  RETURN NULL;
END $$;

CREATE TRIGGER realtime_stock_access AFTER UPDATE OF stocks_enabled ON public.families
FOR EACH ROW WHEN (OLD.stocks_enabled IS DISTINCT FROM NEW.stocks_enabled)
EXECUTE FUNCTION internal.notify_realtime_access();

CREATE TRIGGER realtime_membership_access AFTER INSERT OR DELETE OR UPDATE OF status, user_id, family_id, role
ON public.memberships FOR EACH ROW EXECUTE FUNCTION internal.notify_realtime_access();
