-- 0027 Market service helpers: which symbols to stream, the instrument sync,
-- split candidates, and quotes for the price relay.

-- Which symbols deserve a live stream slot, best first:
--   1 open orders, 2 shorts, 3 longs, 4 watchlists, 5 the popular list.
-- Orders and positions count whatever the family flag (they must fill and be
-- margin-checked); watchlists and popular stocks only for families with
-- stocks on.
CREATE FUNCTION service.stream_wanted()
RETURNS TABLE (symbol text, feed text, priority integer, popular_rank integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT DISTINCT ON (i.symbol) i.symbol, i.feed, w.priority, i.popular_rank
  FROM (
    SELECT instrument_id, 1 AS priority FROM orders WHERE status = 'open'
    UNION ALL
    SELECT instrument_id, CASE WHEN quantity < 0 THEN 2 ELSE 3 END FROM positions
    UNION ALL
    SELECT w.instrument_id, 4 FROM watchlists w
    JOIN memberships m ON m.id = w.membership_id AND m.status = 'active'
    JOIN families f ON f.id = m.family_id
    JOIN instruments i ON i.id = w.instrument_id
    WHERE i.kind = 'crypto' OR f.stocks_enabled
    UNION ALL
    SELECT id, 5 FROM instruments
    WHERE popular_rank IS NOT NULL AND tradable
      AND (kind = 'crypto' OR EXISTS (SELECT 1 FROM families WHERE stocks_enabled))
  ) w
  JOIN instruments i ON i.id = w.instrument_id
  ORDER BY i.symbol, w.priority
$$;

-- The daily sync. p_rows: [{symbol, name, kind, exchange, fractionable,
-- shortable, tradable, feed, vendor_symbol, popular_rank}].
CREATE FUNCTION service.upsert_instruments(p_rows jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_n integer;
BEGIN
  INSERT INTO instruments (symbol, name, kind, exchange, fractionable, shortable, tradable, feed, vendor_symbol,
                           popular_rank, updated_at)
  SELECT upper(r ->> 'symbol'), left(coalesce(nullif(r ->> 'name', ''), r ->> 'symbol'), 200),
         (r ->> 'kind')::instrument_kind, r ->> 'exchange',
         coalesce((r ->> 'fractionable')::boolean, false), coalesce((r ->> 'shortable')::boolean, false),
         coalesce((r ->> 'tradable')::boolean, true), r ->> 'feed', coalesce(r ->> 'vendor_symbol', r ->> 'symbol'),
         (r ->> 'popular_rank')::integer, now()
  FROM jsonb_array_elements(p_rows) r
  WHERE upper(r ->> 'symbol') ~ '^[A-Z0-9.\-]{1,20}$'
  ON CONFLICT (symbol) DO UPDATE SET
    name = excluded.name, kind = excluded.kind, exchange = excluded.exchange,
    fractionable = excluded.fractionable, shortable = excluded.shortable, tradable = excluded.tradable,
    feed = excluded.feed, vendor_symbol = excluded.vendor_symbol, popular_rank = excluded.popular_rank,
    updated_at = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $$;

-- After a full sync of a feed: instruments it no longer lists (not updated
-- since p_before) stop being tradable. Those someone holds or has an order on
-- are returned instead, for service.close_out_instrument.
CREATE FUNCTION service.retire_instruments(p_feed text, p_before timestamptz) RETURNS TABLE (symbol text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  UPDATE instruments i SET tradable = false
  WHERE i.feed = p_feed AND i.tradable AND i.updated_at < p_before
    AND NOT EXISTS (SELECT 1 FROM positions p WHERE p.instrument_id = i.id)
    AND NOT EXISTS (SELECT 1 FROM orders o WHERE o.instrument_id = i.id AND o.status = 'open');
  RETURN QUERY
  SELECT i.symbol FROM instruments i
  WHERE i.feed = p_feed AND i.tradable AND i.updated_at < p_before;
END $$;

-- Stocks someone holds or has an open order on (split checks).
CREATE FUNCTION service.splits_needed() RETURNS TABLE (symbol text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT DISTINCT i.symbol FROM instruments i
  WHERE i.kind <> 'crypto'
    AND (EXISTS (SELECT 1 FROM positions p WHERE p.instrument_id = i.id)
         OR EXISTS (SELECT 1 FROM orders o WHERE o.instrument_id = i.id AND o.status = 'open'))
$$;

-- Latest quotes for the price relay (decimal strings).
CREATE FUNCTION service.quotes(p_symbols text[])
RETURNS TABLE (symbol text, kind public.instrument_kind, price text, price_time timestamptz, prev_close text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT i.symbol, i.kind, internal.dec(q.price), q.price_time, internal.dec(q.prev_close)
  FROM instruments i JOIN quotes q ON q.instrument_id = i.id
  WHERE i.symbol = ANY (p_symbols)
$$;

-- Same as 0022, plus the symbol and feed so the market service needs no lookup.
CREATE OR REPLACE FUNCTION internal.orders_signal(o public.orders, p_action text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT pg_notify('kinomy_orders', json_build_object(
    'order_id', o.id, 'instrument_id', o.instrument_id, 'action', p_action,
    'symbol', i.symbol, 'feed', i.feed, 'type', o.type)::text)
  FROM instruments i WHERE i.id = o.instrument_id
$$;

GRANT EXECUTE ON FUNCTION
  service.stream_wanted(),
  service.upsert_instruments(jsonb),
  service.retire_instruments(text, timestamptz),
  service.splits_needed(),
  service.quotes(text[]) TO kinomy_service;
