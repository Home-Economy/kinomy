-- 0030 Trading exits: auto-sell (take-profit) and loss limit (stop-loss).
--
-- A position has at most one exit pair. Each exit is an ordinary order that
-- closes the whole position: a long's are sells, a short's are covers; the
-- take-profit is a limit order, the stop-loss a stop order. The pair shares
-- an oco_group: when one fills the other is canceled. Exits never expire
-- while their position is open and always match its size: every fill
-- resizes them (internal.sync_exits), and a closed position cancels them.
--
-- An entry (buy or short) can carry the exits to set when it fills
-- (entry_take_profit / entry_stop_loss). They replace any pair the position
-- already has. If the fill lands past a stop or target, the exit is still
-- created and fires on the next trade, as at a broker.
--
-- armed_at: limit and stop orders fill on trades after this moment. It is
-- the placement time, reset when the order's price moves (0031), so a moved
-- order never fills against a trade from before the move.

ALTER TABLE public.orders
  ADD COLUMN exit_role text CHECK (exit_role IN ('take_profit', 'stop_loss')),
  ADD COLUMN oco_group uuid,
  ADD COLUMN entry_take_profit numeric(20,8) CHECK (entry_take_profit > 0),
  ADD COLUMN entry_stop_loss numeric(20,8) CHECK (entry_stop_loss > 0),
  ADD COLUMN armed_at timestamptz;
UPDATE public.orders SET armed_at = placed_at;
ALTER TABLE public.orders
  ALTER COLUMN armed_at SET DEFAULT now(),
  ALTER COLUMN armed_at SET NOT NULL,
  ADD CONSTRAINT orders_exit_shape CHECK (
    exit_role IS NULL OR (expires_at IS NULL AND quantity IS NOT NULL AND oco_group IS NOT NULL
                          AND side IN ('sell', 'cover') AND type IN ('limit', 'stop'))),
  ADD CONSTRAINT orders_entry_exits_side CHECK (
    (entry_take_profit IS NULL AND entry_stop_loss IS NULL) OR side IN ('buy', 'short'));
CREATE INDEX orders_exits_idx ON public.orders (membership_id, instrument_id)
  WHERE exit_role IS NOT NULL AND status = 'open';

-- Same as 0028, except limit and stop orders look at trades after armed_at.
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
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time > o.armed_at
      AND CASE WHEN o.side IN ('buy', 'cover') THEN tk.price <= o.limit_price ELSE tk.price >= o.limit_price END
    ORDER BY tk.trade_time, tk.id LIMIT 1;
  ELSE
    SELECT tk.price AS p, tk.trade_time AS tt INTO t FROM ticks tk
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time > o.armed_at
      AND CASE WHEN o.side IN ('buy', 'cover') THEN tk.price >= o.stop_price ELSE tk.price <= o.stop_price END
    ORDER BY tk.trade_time, tk.id LIMIT 1;
  END IF;
  IF FOUND THEN
    price := t.p; price_time := t.tt;
    RETURN NEXT;
  END IF;
END $$;

-- Exits always track the position, so they don't count as promised shares:
-- a kid can still sell or cover by hand, and the exits shrink afterwards.
CREATE OR REPLACE FUNCTION internal.pending_close_qty(p_member uuid, p_instrument uuid, p_side public.order_side, p_ref numeric)
RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(sum(coalesce(quantity, internal.qty_for_cents(amount_cents, p_ref))), 0)
  FROM orders WHERE membership_id = p_member AND instrument_id = p_instrument AND side = p_side AND status = 'open'
    AND exit_role IS NULL
$$;

-- Long: the target above the reference price and the stop below it; a short
-- the other way round. A NULL price is not set.
CREATE FUNCTION internal.check_exits(p_long boolean, p_ref numeric, p_tp numeric, p_sl numeric) RETURNS void
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF p_ref IS NULL THEN
    RETURN;
  END IF;
  IF (p_tp IS NOT NULL AND (CASE WHEN p_long THEN p_tp <= p_ref ELSE p_tp >= p_ref END))
     OR (p_sl IS NOT NULL AND (CASE WHEN p_long THEN p_sl >= p_ref ELSE p_sl <= p_ref END)) THEN
    PERFORM internal.fail('invalid_exit');
  END IF;
END $$;

-- Replaces the position's exits with a new pair (either price may be NULL;
-- both NULL just removes them). Caller holds the member's exit orders and
-- the position locked, in that order.
CREATE FUNCTION internal.set_exits(p_member uuid, p_instrument uuid, p_tp numeric, p_sl numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  v_id uuid;
  v_group uuid := gen_random_uuid();
  v_side order_side;
  o orders;
BEGIN
  FOR v_id IN
    SELECT id FROM orders
    WHERE membership_id = p_member AND instrument_id = p_instrument AND exit_role IS NOT NULL AND status = 'open'
    ORDER BY id
  LOOP
    PERFORM internal.close_order(v_id, 'canceled', 'replaced');
  END LOOP;

  SELECT * INTO pos FROM positions WHERE membership_id = p_member AND instrument_id = p_instrument;
  IF NOT FOUND OR (p_tp IS NULL AND p_sl IS NULL) THEN
    RETURN;
  END IF;
  v_side := CASE WHEN pos.quantity > 0 THEN 'sell' ELSE 'cover' END;

  IF p_tp IS NOT NULL THEN
    INSERT INTO orders (family_id, membership_id, instrument_id, side, type, quantity, limit_price,
                        reserve_cents, expires_at, exit_role, oco_group, armed_at)
    VALUES (pos.family_id, p_member, p_instrument, v_side, 'limit', abs(pos.quantity), p_tp,
            0, NULL, 'take_profit', v_group, now())
    RETURNING * INTO o;
    PERFORM internal.orders_signal(o, 'placed');
  END IF;
  IF p_sl IS NOT NULL THEN
    INSERT INTO orders (family_id, membership_id, instrument_id, side, type, quantity, stop_price,
                        reserve_cents, expires_at, exit_role, oco_group, armed_at)
    VALUES (pos.family_id, p_member, p_instrument, v_side, 'stop', abs(pos.quantity), p_sl,
            0, NULL, 'stop_loss', v_group, now())
    RETURNING * INTO o;
    PERFORM internal.orders_signal(o, 'placed');
  END IF;
END $$;

-- Makes the position's exits match it: the same size, or canceled when the
-- position is gone or has flipped side. Caller holds them locked.
CREATE FUNCTION internal.sync_exits(p_member uuid, p_instrument uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  o orders;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = p_member AND instrument_id = p_instrument;
  FOR o IN
    SELECT * FROM orders
    WHERE membership_id = p_member AND instrument_id = p_instrument AND exit_role IS NOT NULL AND status = 'open'
    ORDER BY id
  LOOP
    IF pos.membership_id IS NULL OR (o.side = 'sell') <> (pos.quantity > 0) THEN
      PERFORM internal.close_order(o.id, 'canceled', 'position_closed');
    ELSIF o.quantity <> abs(pos.quantity) THEN
      UPDATE orders SET quantity = abs(pos.quantity) WHERE id = o.id;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION internal.cancel_reason_text(p_reason text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p_reason
    WHEN 'insufficient_funds' THEN 'there wasn''t enough cash'
    WHEN 'insufficient_position' THEN 'you don''t have that many shares'
    WHEN 'has_short_position' THEN 'you have a short open'
    WHEN 'has_long_position' THEN 'you own shares of it'
    WHEN 'trading_disabled' THEN 'trading was turned off'
    WHEN 'margin_call' THEN 'your short was bought back'
    WHEN 'oco' THEN 'your other exit filled first'
    WHEN 'replaced' THEN 'you set new exits'
    WHEN 'position_closed' THEN 'the position closed'
    ELSE 'it couldn''t be filled' END
$$;

-- Same as 0023, plus exits: lock the member's exits before the position,
-- cancel the other half of a pair that fills, set an entry's exits, and
-- keep exits the size of the position.
CREATE OR REPLACE FUNCTION internal.try_fill(p_order_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  o orders;
  i instruments;
  kid memberships;
  fp record;
  r jsonb;
  v_text text;
  v_id uuid;
BEGIN
  SELECT * INTO o FROM orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN 'not_found';
  END IF;
  IF o.status <> 'open' THEN
    RETURN o.status::text;
  END IF;
  SELECT * INTO fp FROM internal.fill_price(o);
  IF NOT FOUND THEN
    RETURN 'waiting';
  END IF;
  -- Lock order: this order, then the member's exits on it, then the position.
  PERFORM 1 FROM orders
  WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id
    AND exit_role IS NOT NULL AND status = 'open'
  ORDER BY id FOR UPDATE;
  SELECT * INTO i FROM instruments WHERE id = o.instrument_id;
  SELECT * INTO kid FROM memberships WHERE id = o.membership_id;

  r := CASE o.side
    WHEN 'buy' THEN internal.fill_buy(o, i, fp.price)
    WHEN 'sell' THEN internal.fill_sell(o, i, fp.price)
    WHEN 'short' THEN internal.fill_short(o, i, fp.price)
    ELSE internal.fill_cover(o, i, fp.price) END;

  IF r ? 'cancel' THEN
    PERFORM internal.close_order(o.id, 'canceled', r ->> 'cancel');
    PERFORM internal.notify(o.family_id, o.membership_id, 'order_canceled', 'Order canceled',
      format('Your order for %s was canceled because %s.', i.symbol, internal.cancel_reason_text(r ->> 'cancel')),
      jsonb_build_object('order_id', o.id));
    RETURN 'canceled';
  END IF;

  UPDATE orders SET status = 'filled', filled_at = now(), closed_at = now(), reserve_cents = 0,
    fill_price = fp.price, fill_quantity = (r ->> 'quantity')::numeric, fill_cents = (r ->> 'cents')::bigint,
    transaction_id = (r ->> 'transaction_id')::uuid
  WHERE id = o.id
  RETURNING * INTO o;
  PERFORM internal.orders_signal(o, 'filled');

  IF o.exit_role IS NOT NULL THEN
    FOR v_id IN
      SELECT id FROM orders WHERE oco_group = o.oco_group AND id <> o.id AND status = 'open' ORDER BY id
    LOOP
      PERFORM internal.close_order(v_id, 'canceled', 'oco');
    END LOOP;
  END IF;
  IF o.entry_take_profit IS NOT NULL OR o.entry_stop_loss IS NOT NULL THEN
    PERFORM internal.set_exits(o.membership_id, o.instrument_id, o.entry_take_profit, o.entry_stop_loss);
  END IF;
  PERFORM internal.sync_exits(o.membership_id, o.instrument_id);

  v_text := r ->> 'text';
  PERFORM internal.notify(o.family_id, o.membership_id, 'order_filled',
    CASE o.exit_role WHEN 'take_profit' THEN 'Auto-sell hit' WHEN 'stop_loss' THEN 'Loss limit hit' ELSE 'Order filled' END,
    upper(left(v_text, 1)) || substr(v_text, 2),
    jsonb_build_object('order_id', o.id, 'transaction_id', o.transaction_id));
  PERFORM internal.notify_parents(o.family_id, 'kid_order_filled', 'Trade',
    format('%s %s', kid.display_name, v_text),
    jsonb_build_object('order_id', o.id, 'membership_id', o.membership_id));
  RETURN 'filled';
END $$;
