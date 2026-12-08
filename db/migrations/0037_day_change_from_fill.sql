-- 0037 "Today" counts shares bought today from what was paid for them.
--
-- 0026 valued a position's day change as (price - prev_close) * quantity, so
-- shares bought an hour ago were charged the whole day's move, including the
-- part that happened before the kid owned them. Buying $10 of a stock already
-- down 5% showed -$0.50 "today" the moment it filled, a loss that never
-- happened and that bore no relation to what was invested.
--
-- Now a position splits into:
--   base   held since before today: moves from prev_close
--   new    opened today (buys for a long, shorts for a short): moves from
--          the fill, what was paid (or received) for it
-- Sales today come out of the base first. When today's fills exceed what is
-- still held, the new part is capped at the position and its cents scaled to
-- match. "Today" is the trading day of the instrument's latest quote, the day
-- its prev_close belongs to.

CREATE FUNCTION internal.position_day_split(p public.positions)
RETURNS TABLE (base_qty numeric, new_qty numeric, new_cents bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  WITH d AS (
    SELECT i.kind, internal.trading_day(i.kind, coalesce(q.price_time, now())) AS day
    FROM instruments i LEFT JOIN quotes q ON q.instrument_id = i.id
    WHERE i.id = p.instrument_id
  ), f AS (
    SELECT coalesce(sum(o.fill_quantity), 0) AS qty, coalesce(sum(o.fill_cents), 0)::numeric AS cents
    FROM orders o, d
    WHERE o.membership_id = p.membership_id AND o.instrument_id = p.instrument_id
      AND o.status = 'filled'
      AND o.side = (CASE WHEN p.quantity > 0 THEN 'buy' ELSE 'short' END)::public.order_side
      AND internal.trading_day(d.kind, o.filled_at) >= d.day
  )
  SELECT abs(p.quantity) - least(f.qty, abs(p.quantity)),
         least(f.qty, abs(p.quantity)),
         (CASE WHEN f.qty > abs(p.quantity) THEN round(f.cents * abs(p.quantity) / f.qty) ELSE f.cents END)::bigint
  FROM f
$$;

CREATE OR REPLACE FUNCTION internal.position_day_change_cents(p public.positions) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce((
    SELECT CASE WHEN p.quantity > 0
      THEN coalesce(round((q.price - q.prev_close) * s.base_qty * 100), 0)
           + internal.proceeds_cents(s.new_qty, q.price) - s.new_cents
      ELSE -coalesce(round((q.price - q.prev_close) * s.base_qty * 100), 0)
           + s.new_cents - internal.cost_cents(s.new_qty, q.price) END
    FROM quotes q, internal.position_day_split(p) s
    WHERE q.instrument_id = p.instrument_id), 0)::bigint
$$;

-- As in 0031, plus the split so clients can value "today" at live prices.
CREATE OR REPLACE FUNCTION internal.position_json(p public.positions) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT internal.quote_json(i) || jsonb_build_object(
    'side', CASE WHEN p.quantity > 0 THEN 'long' ELSE 'short' END,
    'quantity', internal.dec(p.quantity),
    'avg_cost', internal.dec(round(CASE WHEN p.quantity > 0 THEN p.cost_basis_cents / 100.0 / p.quantity
                                        ELSE p.entry_value_cents / 100.0 / abs(p.quantity) END, 8)),
    'cost_basis_cents', p.cost_basis_cents,
    'entry_value_cents', p.entry_value_cents,
    'margin_cents', p.margin_cents,
    'value_cents', internal.position_value_cents(p),
    'gain_cents', CASE WHEN p.quantity > 0
                       THEN internal.proceeds_cents(p.quantity, internal.mark_price(p)) - p.cost_basis_cents
                       ELSE p.entry_value_cents - internal.cost_cents(abs(p.quantity), internal.mark_price(p)) END,
    'day_change_cents', internal.position_day_change_cents(p),
    'day_base_quantity', internal.dec(s.base_qty),
    'day_new_quantity', internal.dec(s.new_qty),
    'day_new_cents', s.new_cents,
    'coverage', CASE WHEN p.quantity < 0 THEN internal.dec(round(internal.coverage_ratio(p, internal.mark_price(p)), 4)) END,
    'opened_at', p.opened_at,
    'exits', internal.position_exits_json(p))
  FROM instruments i, internal.position_day_split(p) s WHERE i.id = p.instrument_id
$$;
