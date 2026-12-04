-- 0026 Trading reads: market status and search, instrument detail, portfolio,
-- orders, watchlists, portfolio history, leaderboard, chart drawings and desk
-- layouts, and the Home investing summary.
--
-- Prices and quantities go out as decimal strings; money as integer cents.
-- Stock prices are shown only to families with stocks_enabled (and to a kid
-- who still holds a position after it was switched off, so they can sell).

-- Market clock (written by the market service every minute) -------------------------------

CREATE TABLE public.market_clock (
  id         boolean PRIMARY KEY DEFAULT true CHECK (id),
  is_open    boolean NOT NULL,
  next_open  timestamptz,
  next_close timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.market_clock ENABLE ROW LEVEL SECURITY;
CREATE POLICY market_clock_read ON public.market_clock FOR SELECT TO kinomy_user USING (true);
GRANT SELECT ON public.market_clock TO kinomy_user;

CREATE FUNCTION service.set_market_clock(p_is_open boolean, p_next_open timestamptz, p_next_close timestamptz)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  INSERT INTO market_clock (id, is_open, next_open, next_close) VALUES (true, p_is_open, p_next_open, p_next_close)
  ON CONFLICT (id) DO UPDATE SET is_open = excluded.is_open, next_open = excluded.next_open,
    next_close = excluded.next_close, updated_at = now()
$$;

-- Helpers -------------------------------------------------------------------------------------

CREATE FUNCTION internal.can_see(p_family_id uuid, p_member uuid, p_instrument public.instruments) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT p_instrument.kind = 'crypto'
      OR (SELECT stocks_enabled FROM families WHERE id = p_family_id)
      OR EXISTS (SELECT 1 FROM positions WHERE membership_id = p_member AND instrument_id = p_instrument.id)
$$;

CREATE FUNCTION internal.change_pct(p_price numeric, p_prev numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_prev > 0 AND p_price IS NOT NULL THEN trim_scale(round((p_price - p_prev) / p_prev * 100, 2))::text END
$$;

CREATE FUNCTION internal.quote_json(i public.instruments) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'symbol', i.symbol, 'name', i.name, 'kind', i.kind,
    'price', internal.dec(q.price), 'price_time', q.price_time, 'prev_close', internal.dec(q.prev_close),
    'change_pct', internal.change_pct(q.price, q.prev_close))
  FROM (SELECT 1) x LEFT JOIN quotes q ON q.instrument_id = i.id
$$;

CREATE FUNCTION internal.position_value_cents(p public.positions) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT CASE WHEN p.quantity > 0 THEN internal.proceeds_cents(p.quantity, internal.mark_price(p))
              ELSE greatest(p.margin_cents + p.entry_value_cents
                            - internal.cost_cents(abs(p.quantity), internal.mark_price(p)), 0) END
$$;

CREATE FUNCTION internal.position_day_change_cents(p public.positions) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(round((q.price - q.prev_close) * p.quantity * 100), 0)::bigint
  FROM (SELECT 1) x LEFT JOIN quotes q ON q.instrument_id = p.instrument_id
$$;

CREATE FUNCTION internal.position_json(p public.positions) RETURNS jsonb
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
    'coverage', CASE WHEN p.quantity < 0 THEN internal.dec(round(internal.coverage_ratio(p, internal.mark_price(p)), 4)) END,
    'opened_at', p.opened_at)
  FROM instruments i WHERE i.id = p.instrument_id
$$;

CREATE FUNCTION internal.portfolio_json(m public.memberships) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'membership_id', m.id,
    'value_cents', internal.portfolio_value_cents(m.id),
    'day_change_cents', coalesce((SELECT sum(internal.position_day_change_cents(p)) FROM positions p
                                  WHERE p.membership_id = m.id), 0)::bigint,
    'cash_cents', (SELECT balance_cents FROM accounts WHERE membership_id = m.id AND type = 'cash'),
    'buying_power_cents', greatest(internal.buying_power_cents(m.id), 0),
    'invested_cents', internal.invested_cents(m.id),
    'cap_cents', internal.cap_cents(m),
    'controls', jsonb_build_object('trading_enabled', m.trading_enabled, 'shorting_enabled', m.shorting_enabled,
                                   'investing_cap_pct', m.investing_cap_pct, 'frozen', m.frozen),
    'positions', coalesce((SELECT jsonb_agg(internal.position_json(p) ORDER BY i.symbol)
                           FROM positions p JOIN instruments i ON i.id = p.instrument_id
                           WHERE p.membership_id = m.id), '[]'::jsonb))
$$;

-- The kid a call is about: a kid can only mean themselves; a parent must
-- name a kid in their family.
CREATE FUNCTION internal.subject_kid(me public.memberships, p_kid_id uuid) RETURNS public.memberships
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF me.role = 'kid' THEN
    IF p_kid_id IS NOT NULL AND p_kid_id <> me.id THEN
      PERFORM internal.fail('parent_only');
    END IF;
    RETURN me;
  END IF;
  IF p_kid_id IS NULL THEN
    PERFORM internal.fail('kid_required');
  END IF;
  RETURN internal.require_kid(me.family_id, p_kid_id);
END $$;

-- Market ----------------------------------------------------------------------------------------

CREATE FUNCTION api.market_status(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  c market_clock;
  v_stocks boolean := (SELECT stocks_enabled FROM families WHERE id = p_family_id);
  v_alpaca timestamptz := (SELECT through FROM feed_watermarks WHERE feed = 'alpaca');
  v_coinbase timestamptz := (SELECT through FROM feed_watermarks WHERE feed = 'coinbase');
BEGIN
  SELECT * INTO c FROM market_clock;
  RETURN jsonb_build_object('ok', true,
    'stocks_enabled', v_stocks,
    'market_open', coalesce(c.is_open, false),
    'next_open', c.next_open, 'next_close', c.next_close,
    'stock_feed_stale', coalesce(c.is_open, false) AND (v_alpaca IS NULL OR v_alpaca < now() - interval '60 seconds'),
    'crypto_feed_stale', v_coinbase IS NULL OR v_coinbase < now() - interval '60 seconds');
END $$;

-- Symbol-prefix matches first, then names. An empty query lists popular ones.
CREATE FUNCTION api.market_search(p_family_id uuid, p_query text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_stocks boolean := (SELECT stocks_enabled FROM families WHERE id = p_family_id);
  v_q text := btrim(coalesce(p_query, ''));
  v_like text := replace(replace(replace(lower(btrim(coalesce(p_query, ''))), '\', '\\'), '%', '\%'), '_', '\_');
BEGIN
  IF char_length(v_q) > 40 THEN
    PERFORM internal.fail('invalid_input', 'query');
  END IF;
  RETURN jsonb_build_object('ok', true, 'results', coalesce((
    SELECT jsonb_agg(internal.quote_json(r.inst) ORDER BY r.rank, r.pop NULLS LAST, char_length(r.sym), r.sym)
    FROM (
      SELECT i AS inst, i.symbol AS sym, i.popular_rank AS pop,
             CASE WHEN v_q = '' THEN 2
                  WHEN i.symbol = upper(v_q) THEN 0
                  WHEN i.symbol LIKE upper(v_like) || '%' THEN 1 ELSE 2 END AS rank
      FROM instruments i
      WHERE i.tradable AND (i.kind = 'crypto' OR v_stocks)
        AND (CASE WHEN v_q = '' THEN i.popular_rank IS NOT NULL
                  ELSE i.symbol LIKE upper(v_like) || '%'
                       OR lower(i.name) LIKE v_like || '%' OR lower(i.name) LIKE '% ' || v_like || '%' END)
      ORDER BY rank, i.popular_rank NULLS LAST, char_length(i.symbol), i.symbol
      LIMIT 20) r), '[]'::jsonb));
END $$;

CREATE FUNCTION api.instrument(p_family_id uuid, p_symbol text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  i instruments;
  pos positions;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, '')));
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF NOT internal.can_see(p_family_id, me.id, i) THEN
    PERFORM internal.fail('stocks_disabled');
  END IF;
  SELECT * INTO pos FROM positions WHERE membership_id = me.id AND instrument_id = i.id;
  RETURN jsonb_build_object('ok', true) || internal.quote_json(i) || jsonb_build_object(
    'exchange', i.exchange, 'fractionable', i.fractionable, 'shortable', i.shortable, 'tradable', i.tradable,
    'position', CASE WHEN pos.membership_id IS NOT NULL THEN internal.position_json(pos) END,
    'open_orders', coalesce((
      SELECT jsonb_agg(internal.order_json(o) ORDER BY o.seq DESC) FROM orders o
      WHERE o.instrument_id = i.id AND o.status = 'open'
        AND (o.membership_id = me.id OR (me.role = 'parent' AND o.family_id = p_family_id))), '[]'::jsonb),
    'watching', EXISTS (SELECT 1 FROM watchlists WHERE membership_id = me.id AND instrument_id = i.id));
END $$;

-- Portfolio and orders ----------------------------------------------------------------------------

CREATE FUNCTION api.portfolio(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kid_only');
  END IF;
  RETURN jsonb_build_object('ok', true) || internal.portfolio_json(me);
END $$;

CREATE FUNCTION api.kid_portfolio(p_family_id uuid, p_kid_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
BEGIN
  RETURN jsonb_build_object('ok', true) || internal.portfolio_json(kid) || jsonb_build_object(
    'orders', coalesce((SELECT jsonb_agg(internal.order_json(x) ORDER BY x.seq DESC) FROM (
      SELECT * FROM orders WHERE membership_id = kid.id ORDER BY seq DESC LIMIT 50) x), '[]'::jsonb));
END $$;

-- Newest first. p_status: 'open', 'done' (filled/canceled/expired) or NULL.
-- Kids see their own; parents one kid's (p_kid_id) or every kid's (NULL).
CREATE FUNCTION api.orders(
  p_family_id uuid, p_kid_id uuid, p_status text, p_before_seq bigint, p_limit integer
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_kid uuid;
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  v_items jsonb;
  v_last bigint;
  v_count integer;
BEGIN
  IF p_status IS NOT NULL AND p_status NOT IN ('open', 'done') THEN
    PERFORM internal.fail('invalid_input', 'status');
  END IF;
  IF me.role = 'kid' OR p_kid_id IS NOT NULL THEN
    v_kid := (internal.subject_kid(me, p_kid_id)).id;
  END IF;
  SELECT jsonb_agg(internal.order_json(x) ORDER BY x.seq DESC), min(x.seq), count(*)
  INTO v_items, v_last, v_count
  FROM (
    SELECT * FROM orders o
    WHERE o.family_id = p_family_id
      AND (v_kid IS NULL OR o.membership_id = v_kid)
      AND (p_status IS NULL OR (p_status = 'open') = (o.status = 'open'))
      AND (p_before_seq IS NULL OR o.seq < p_before_seq)
    ORDER BY o.seq DESC LIMIT v_limit) x;
  RETURN jsonb_build_object('ok', true, 'orders', coalesce(v_items, '[]'::jsonb),
    'next_before_seq', CASE WHEN v_count = v_limit THEN v_last END);
END $$;

-- Watchlists ----------------------------------------------------------------------------------------

CREATE FUNCTION api.watchlist(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  RETURN jsonb_build_object('ok', true, 'items', coalesce((
    SELECT jsonb_agg(internal.quote_json(i) ORDER BY w.sort_order, i.symbol)
    FROM watchlists w JOIN instruments i ON i.id = w.instrument_id
    WHERE w.membership_id = me.id AND internal.can_see(p_family_id, me.id, i)), '[]'::jsonb));
END $$;

-- Replaces the caller's watchlist with p_symbols, in that order (at most 50).
CREATE FUNCTION api.set_watchlist(p_family_id uuid, p_symbols text[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_symbol text;
  v_n integer := 0;
  i instruments;
BEGIN
  IF coalesce(array_length(p_symbols, 1), 0) > 50 THEN
    PERFORM internal.fail('invalid_input', 'at most 50 symbols');
  END IF;
  DELETE FROM watchlists WHERE membership_id = me.id;
  FOREACH v_symbol IN ARRAY coalesce(p_symbols, '{}') LOOP
    SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(v_symbol, '')));
    IF NOT FOUND THEN
      PERFORM internal.fail('instrument_not_found', v_symbol);
    END IF;
    IF NOT internal.can_see(p_family_id, me.id, i) THEN
      PERFORM internal.fail('stocks_disabled');
    END IF;
    v_n := v_n + 1;
    INSERT INTO watchlists (membership_id, instrument_id, sort_order) VALUES (me.id, i.id, v_n)
    ON CONFLICT DO NOTHING;
  END LOOP;
  RETURN api.watchlist(p_family_id);
END $$;

-- Portfolio snapshots and history -----------------------------------------------------------------

-- Money a member moved into their positions (+) or took out (-) in the
-- window: minus the sum of their Cash entries in trading transactions.
CREATE FUNCTION internal.trading_net_flow_cents(p_member uuid, p_after timestamptz, p_through timestamptz) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(-sum(e.amount_cents), 0)::bigint
  FROM entries e JOIN transactions t ON t.id = e.transaction_id
  WHERE e.account_id = internal.account_id(p_member, 'cash')
    AND t.kind IN ('trade_buy', 'trade_sell', 'short_open', 'short_cover', 'margin_call', 'position_closeout')
    AND (p_after IS NULL OR t.created_at > p_after) AND t.created_at <= p_through
$$;

-- Intraday: every kid holding a position. Daily: every kid who has ever
-- traded. Idempotent per (kid, kind, moment).
CREATE FUNCTION service.record_snapshots(p_kind text, p_now timestamptz) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_member uuid;
  v_prev timestamptz;
  v_n integer := 0;
BEGIN
  IF p_kind NOT IN ('intraday', 'daily') THEN
    PERFORM internal.fail('invalid_input', 'kind');
  END IF;
  FOR v_member IN
    SELECT m.id FROM memberships m
    WHERE m.role = 'kid' AND m.status = 'active'
      AND (EXISTS (SELECT 1 FROM positions p WHERE p.membership_id = m.id)
           OR (p_kind = 'daily' AND EXISTS (SELECT 1 FROM orders o WHERE o.membership_id = m.id AND o.status = 'filled')))
  LOOP
    SELECT max(at) INTO v_prev FROM portfolio_snapshots WHERE membership_id = v_member AND kind = p_kind AND at <= p_now;
    INSERT INTO portfolio_snapshots (membership_id, at, kind, value_cents, net_flow_cents)
    VALUES (v_member, p_now, p_kind, internal.portfolio_value_cents(v_member),
            internal.trading_net_flow_cents(v_member, v_prev, p_now))
    ON CONFLICT DO NOTHING;
    IF FOUND THEN
      v_n := v_n + 1;
    END IF;
  END LOOP;
  RETURN v_n;
END $$;

-- 1D: intraday since the start of today (New York); 1W: intraday, 7 days;
-- 1M / 1Y / ALL: daily. Ends with a live point.
CREATE FUNCTION api.portfolio_history(p_family_id uuid, p_kid_id uuid, p_range text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  kid memberships := internal.subject_kid(me, p_kid_id);
  v_kind text;
  v_since timestamptz;
BEGIN
  CASE coalesce(p_range, '1D')
    WHEN '1D' THEN v_kind := 'intraday';
      v_since := date_trunc('day', now() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York';
    WHEN '1W' THEN v_kind := 'intraday'; v_since := now() - interval '7 days';
    WHEN '1M' THEN v_kind := 'daily'; v_since := now() - interval '1 month';
    WHEN '1Y' THEN v_kind := 'daily'; v_since := now() - interval '1 year';
    WHEN 'ALL' THEN v_kind := 'daily'; v_since := '-infinity';
    ELSE PERFORM internal.fail('invalid_input', 'range');
  END CASE;
  RETURN jsonb_build_object('ok', true, 'range', coalesce(p_range, '1D'), 'points', coalesce((
    SELECT jsonb_agg(jsonb_build_object('at', s.at, 'value_cents', s.value_cents) ORDER BY s.at)
    FROM portfolio_snapshots s WHERE s.membership_id = kid.id AND s.kind = v_kind AND s.at >= v_since AND s.at < now()),
    '[]'::jsonb) || jsonb_build_array(jsonb_build_object('at', now(), 'value_cents', internal.portfolio_value_cents(kid.id))));
END $$;

-- Time-weighted return of a kid since p_since, chaining daily snapshots and
-- a live point: per step r = (V_t - F_t) / V_{t-1} - 1, or V_t / F_t - 1
-- when starting from nothing. NULL if the kid has never traded.
CREATE FUNCTION internal.time_weighted_bps(p_member uuid, p_since timestamptz) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  s record;
  v_prev numeric;
  v_last_at timestamptz;
  v_growth numeric := 1;
  v_value bigint;
  v_flow bigint;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM orders WHERE membership_id = p_member AND status = 'filled') THEN
    RETURN NULL;
  END IF;
  SELECT value_cents, at INTO v_prev, v_last_at FROM portfolio_snapshots
  WHERE membership_id = p_member AND kind = 'daily' AND at < p_since ORDER BY at DESC LIMIT 1;
  v_prev := coalesce(v_prev, 0);

  FOR s IN
    SELECT value_cents, net_flow_cents, at FROM portfolio_snapshots
    WHERE membership_id = p_member AND kind = 'daily' AND at >= p_since AND at <= now() ORDER BY at
  LOOP
    v_growth := v_growth * (1 + internal.period_return(v_prev, s.value_cents, s.net_flow_cents));
    v_prev := s.value_cents;
    v_last_at := s.at;
  END LOOP;

  v_value := internal.portfolio_value_cents(p_member);
  v_flow := internal.trading_net_flow_cents(p_member, v_last_at, now());
  v_growth := v_growth * (1 + internal.period_return(v_prev, v_value, v_flow));
  RETURN round((v_growth - 1) * 10000)::integer;
END $$;

CREATE FUNCTION internal.period_return(p_prev numeric, p_value numeric, p_flow numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_prev > 0 THEN (p_value - p_flow) / p_prev - 1
              WHEN p_flow > 0 THEN p_value / p_flow - 1
              ELSE 0 END
$$;

CREATE FUNCTION api.leaderboard(p_family_id uuid, p_period text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_since timestamptz;
BEGIN
  v_since := CASE coalesce(p_period, 'week')
    WHEN 'week' THEN now() - interval '7 days'
    WHEN 'month' THEN now() - interval '1 month'
    WHEN 'all' THEN '-infinity'::timestamptz END;
  IF v_since IS NULL THEN
    PERFORM internal.fail('invalid_input', 'period');
  END IF;
  RETURN jsonb_build_object('ok', true, 'period', coalesce(p_period, 'week'), 'entries', coalesce((
    SELECT jsonb_agg(jsonb_build_object('membership_id', x.id, 'display_name', x.display_name, 'handle', x.handle,
                                        'return_bps', x.bps, 'investing', x.bps IS NOT NULL)
                     ORDER BY x.bps DESC NULLS LAST, x.display_name)
    FROM (SELECT m.id, m.display_name, m.handle, internal.time_weighted_bps(m.id, v_since) AS bps
          FROM memberships m
          WHERE m.family_id = p_family_id AND m.role = 'kid' AND m.status = 'active') x), '[]'::jsonb));
END $$;

-- Chart drawings and desk layout (per signed-in user) -------------------------------------------------

CREATE FUNCTION api.drawings(p_symbol text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.current_sub();
BEGIN
  IF v_sub IS NULL THEN
    PERFORM internal.fail('not_authenticated');
  END IF;
  RETURN jsonb_build_object('ok', true, 'drawings', coalesce((
    SELECT d.drawings FROM chart_drawings d JOIN instruments i ON i.id = d.instrument_id
    WHERE d.user_id = v_sub AND i.symbol = upper(btrim(coalesce(p_symbol, '')))), '[]'::jsonb));
END $$;

CREATE FUNCTION api.save_drawings(p_symbol text, p_drawings jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_sub text := internal.require_user();
  v_id uuid := (SELECT id FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, ''))));
BEGIN
  IF v_id IS NULL THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF p_drawings IS NULL OR jsonb_typeof(p_drawings) <> 'array' OR octet_length(p_drawings::text) > 65536 THEN
    PERFORM internal.fail('invalid_input', 'drawings');
  END IF;
  INSERT INTO chart_drawings (user_id, instrument_id, drawings) VALUES (v_sub, v_id, p_drawings)
  ON CONFLICT (user_id, instrument_id) DO UPDATE SET drawings = excluded.drawings, updated_at = now();
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE FUNCTION api.desk_layout() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.current_sub();
BEGIN
  IF v_sub IS NULL THEN
    PERFORM internal.fail('not_authenticated');
  END IF;
  RETURN jsonb_build_object('ok', true, 'layout', (SELECT layout FROM desk_layouts WHERE user_id = v_sub));
END $$;

CREATE FUNCTION api.save_desk_layout(p_layout jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.require_user();
BEGIN
  IF p_layout IS NULL OR jsonb_typeof(p_layout) <> 'object' OR octet_length(p_layout::text) > 16384 THEN
    PERFORM internal.fail('invalid_input', 'layout');
  END IF;
  INSERT INTO desk_layouts (user_id, layout) VALUES (v_sub, p_layout)
  ON CONFLICT (user_id) DO UPDATE SET layout = excluded.layout, updated_at = now();
  RETURN jsonb_build_object('ok', true);
END $$;

-- Home ------------------------------------------------------------------------------------------------
-- Same as 0017, plus investing (kids: positions value and day change).
CREATE OR REPLACE FUNCTION api.home(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  f families;
  v_week_start timestamptz;
  v_balances jsonb;
BEGIN
  SELECT * INTO f FROM families WHERE id = p_family_id;
  v_week_start := date_trunc('week', now() AT TIME ZONE f.timezone) AT TIME ZONE f.timezone;

  IF me.role = 'kid' THEN
    v_balances := jsonb_build_object(
      'cash_cents', (SELECT balance_cents FROM accounts WHERE membership_id = me.id AND type = 'cash'),
      'savings_cents', (SELECT balance_cents FROM accounts WHERE membership_id = me.id AND type = 'savings'),
      -- Net money in/out since the start of the local week (Monday);
      -- moves between Cash and Savings don't count.
      'week_change_cents', (
        SELECT coalesce(sum(e.amount_cents), 0)
        FROM entries e JOIN accounts a ON a.id = e.account_id JOIN transactions t ON t.id = e.transaction_id
        WHERE a.membership_id = me.id AND e.created_at >= v_week_start
          AND t.kind NOT IN ('savings_deposit', 'savings_withdrawal')),
      'interest_accrued_this_month', (
        SELECT coalesce(sum(ia.amount), 0) FROM interest_accruals ia
        WHERE ia.account_id = internal.account_id(me.id, 'savings')
          AND ia.accrual_date >= date_trunc('month', now() AT TIME ZONE f.timezone)::date),
      'treasury_cents', NULL);
  ELSE
    v_balances := jsonb_build_object(
      'cash_cents', NULL, 'savings_cents', NULL, 'week_change_cents', NULL,
      'treasury_cents', (SELECT balance_cents FROM accounts WHERE family_id = p_family_id AND type = 'treasury'));
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'family', jsonb_build_object('id', f.id, 'name', f.name, 'timezone', f.timezone, 'savings_rate_bps', f.savings_rate_bps),
    'me', jsonb_build_object(
      'membership_id', me.id, 'role', me.role, 'handle', me.handle, 'display_name', me.display_name,
      'frozen', me.frozen, 'daily_send_limit_cents', me.daily_send_limit_cents,
      'sent_today_cents', CASE WHEN me.role = 'kid' THEN internal.sent_today_cents(me) END,
      'has_pin', EXISTS (SELECT 1 FROM member_pins WHERE membership_id = me.id)),
    'balances', v_balances,
    'members', coalesce((
      SELECT jsonb_agg(internal.member_card(m.id) ORDER BY m.role, m.display_name)
      FROM memberships m WHERE m.family_id = p_family_id AND m.status = 'active'), '[]'::jsonb),
    'requests_incoming', coalesce((
      SELECT jsonb_agg(jsonb_build_object('request_id', r.id, 'from', internal.member_card(r.requester_id),
               'amount_cents', r.amount_cents, 'memo', r.memo, 'created_at', r.created_at) ORDER BY r.created_at DESC)
      FROM money_requests r WHERE r.payer_id = me.id AND r.status = 'pending'), '[]'::jsonb),
    'requests_outgoing', coalesce((
      SELECT jsonb_agg(jsonb_build_object('request_id', r.id, 'to', internal.member_card(r.payer_id),
               'amount_cents', r.amount_cents, 'memo', r.memo, 'created_at', r.created_at) ORDER BY r.created_at DESC)
      FROM money_requests r WHERE r.requester_id = me.id AND r.status = 'pending'), '[]'::jsonb),
    'unread_notifications', (SELECT count(*) FROM notifications WHERE recipient_id = me.id AND read_at IS NULL),
    'to_hand_over_count', CASE WHEN me.role = 'parent' THEN (
      SELECT count(*) FROM store_sales WHERE family_id = p_family_id AND status = 'to_hand_over') END,
    'store_requests', CASE WHEN me.role = 'kid' THEN coalesce((
      SELECT jsonb_agg(internal.sale_json(s.id) ORDER BY s.seq DESC)
      FROM store_sales s WHERE s.kid_id = me.id AND s.status = 'awaiting_payment' AND s.expires_at > now()), '[]'::jsonb)
      ELSE '[]'::jsonb END,
    'investing', CASE WHEN me.role = 'kid' THEN jsonb_build_object(
      'value_cents', internal.portfolio_value_cents(me.id),
      'day_change_cents', coalesce((SELECT sum(internal.position_day_change_cents(p)) FROM positions p
                                    WHERE p.membership_id = me.id), 0)::bigint,
      'trading_enabled', me.trading_enabled) END);
END $$;

GRANT EXECUTE ON FUNCTION
  api.market_status(uuid),
  api.market_search(uuid, text),
  api.instrument(uuid, text),
  api.portfolio(uuid),
  api.kid_portfolio(uuid, uuid),
  api.orders(uuid, uuid, text, bigint, integer),
  api.watchlist(uuid),
  api.set_watchlist(uuid, text[]),
  api.portfolio_history(uuid, uuid, text),
  api.leaderboard(uuid, text),
  api.drawings(text),
  api.save_drawings(text, jsonb),
  api.desk_layout(),
  api.save_desk_layout(jsonb) TO kinomy_user;
GRANT EXECUTE ON FUNCTION
  service.set_market_clock(boolean, timestamptz, timestamptz),
  service.record_snapshots(text, timestamptz) TO kinomy_service;

-- Daily close snapshot (21:05 UTC is after the US close; crypto included).
DO $$
BEGIN
  IF current_setting('cron.database_name', true) = current_database() THEN
    PERFORM cron.schedule('kinomy-snapshots-daily', '5 21 * * *', $c$SELECT service.record_snapshots('daily', now())$c$);
  END IF;
END $$;
