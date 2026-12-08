-- 0037 Performance indexes and hot read RPC optimizations.
--
-- 1. Missing partial, covering, and trigram indexes for hot mobile reads.
-- 2. Read-only internal.require_member (no INSERT INTO users on every read).
-- 3. Lightweight api.instrument_access for /api/market/bars authorization.
-- 4. Single-CTE internal.portfolio_json & streamlined api.instrument (eliminates
--    ~100+ un-inlineable SECURITY DEFINER lookups per call).
-- 5. Indexed api.market_search and e.created_at filter in trading_net_flow_cents.

CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- Hot-path indexes ------------------------------------------------------------

CREATE INDEX IF NOT EXISTS notifications_unread_idx
  ON public.notifications (recipient_id)
  WHERE read_at IS NULL;

CREATE INDEX IF NOT EXISTS orders_member_open_idx
  ON public.orders (membership_id, seq DESC)
  WHERE status = 'open';

CREATE INDEX IF NOT EXISTS orders_family_open_idx
  ON public.orders (family_id, seq DESC)
  WHERE status = 'open';

CREATE INDEX IF NOT EXISTS store_sales_kid_seq_idx
  ON public.store_sales (kid_id, seq DESC);

CREATE INDEX IF NOT EXISTS store_sales_family_paid_idx
  ON public.store_sales (family_id, paid_at DESC)
  WHERE status = 'handed_over';

CREATE INDEX IF NOT EXISTS chore_occurrences_recent_idx
  ON public.chore_occurrences (family_id, status, coalesce(reviewed_at, due_at) DESC);

CREATE INDEX IF NOT EXISTS instruments_symbol_pattern_idx
  ON public.instruments (symbol text_pattern_ops)
  WHERE tradable;

CREATE INDEX IF NOT EXISTS instruments_popular_idx
  ON public.instruments (popular_rank)
  WHERE tradable AND popular_rank IS NOT NULL;

CREATE INDEX IF NOT EXISTS instruments_name_trgm_idx
  ON public.instruments USING gin (lower(name) gin_trgm_ops)
  WHERE tradable;

CREATE INDEX IF NOT EXISTS ticks_instrument_time_cover_idx
  ON public.ticks (instrument_id, trade_time, id)
  INCLUDE (price, size);

-- Read-only membership check --------------------------------------------------
-- memberships.user_id references users(id), so any active member already has a
-- users row. Avoiding internal.require_user() eliminates write-path DML on 100%
-- of family-scoped read RPCs.

CREATE OR REPLACE FUNCTION internal.require_member(p_family_id uuid) RETURNS public.memberships
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_sub text := internal.current_sub();
  m memberships;
BEGIN
  IF v_sub IS NULL THEN
    PERFORM internal.fail('not_authenticated');
  END IF;
  SELECT * INTO m FROM memberships
  WHERE family_id = p_family_id AND user_id = v_sub AND status = 'active';
  IF NOT FOUND THEN
    PERFORM internal.fail('not_a_member');
  END IF;
  RETURN m;
END $$;

-- Lightweight bar access check for GET /api/market/bars -----------------------

CREATE OR REPLACE FUNCTION api.instrument_access(p_family_id uuid, p_symbol text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  i instruments;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, '')));
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF NOT internal.can_see(p_family_id, me.id, i) THEN
    PERFORM internal.fail('stocks_disabled');
  END IF;
  RETURN jsonb_build_object('ok', true, 'symbol', i.symbol, 'kind', i.kind);
END $$;

REVOKE ALL ON FUNCTION api.instrument_access(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.instrument_access(uuid, text) TO kinomy_user;

-- Single-CTE portfolio_json ---------------------------------------------------
-- Joins positions, instruments, quotes, accounts, and open orders once instead
-- of ~8P-9P separate SECURITY DEFINER lookups.

CREATE OR REPLACE FUNCTION internal.portfolio_json(m public.memberships) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  WITH acct AS (
    SELECT
      coalesce(max(balance_cents) FILTER (WHERE type = 'cash'), 0)::bigint AS cash_cents,
      coalesce(max(balance_cents) FILTER (WHERE type = 'savings'), 0)::bigint AS savings_cents
    FROM accounts
    WHERE membership_id = m.id AND type IN ('cash', 'savings')
  ),
  open_res AS (
    SELECT coalesce(sum(reserve_cents), 0)::bigint AS reserve_cents
    FROM orders
    WHERE membership_id = m.id AND status = 'open'
  ),
  exits AS (
    SELECT DISTINCT ON (instrument_id, exit_role)
      instrument_id,
      exit_role,
      id AS order_id,
      CASE WHEN exit_role = 'take_profit' THEN limit_price ELSE stop_price END AS exit_price
    FROM orders
    WHERE membership_id = m.id AND exit_role IS NOT NULL AND status = 'open'
    ORDER BY instrument_id, exit_role, seq DESC
  ),
  exits_by_inst AS (
    SELECT
      instrument_id,
      jsonb_build_object(
        'take_profit', (array_agg(jsonb_build_object('order_id', order_id, 'price', internal.dec(exit_price)))
                        FILTER (WHERE exit_role = 'take_profit'))[1],
        'stop_loss', (array_agg(jsonb_build_object('order_id', order_id, 'price', internal.dec(exit_price)))
                      FILTER (WHERE exit_role = 'stop_loss'))[1]
      ) AS exits_json
    FROM exits
    GROUP BY instrument_id
  ),
  pos_raw AS (
    SELECT
      p.*,
      i.symbol,
      i.name,
      i.kind,
      q.price AS q_price,
      q.price_time AS q_price_time,
      q.prev_close AS q_prev_close,
      coalesce(q.price,
               CASE WHEN p.quantity > 0 THEN p.cost_basis_cents / 100.0 / p.quantity
                    ELSE p.entry_value_cents / 100.0 / abs(p.quantity) END) AS mark_px,
      coalesce(round((q.price - q.prev_close) * p.quantity * 100), 0)::bigint AS day_chg_cents,
      coalesce(eb.exits_json, jsonb_build_object('take_profit', NULL, 'stop_loss', NULL)) AS exits_json
    FROM positions p
    JOIN instruments i ON i.id = p.instrument_id
    LEFT JOIN quotes q ON q.instrument_id = p.instrument_id
    LEFT JOIN exits_by_inst eb ON eb.instrument_id = p.instrument_id
    WHERE p.membership_id = m.id
  ),
  pos_calc AS (
    SELECT
      pr.*,
      CASE WHEN pr.quantity > 0
           THEN internal.proceeds_cents(pr.quantity, pr.mark_px)
           ELSE greatest(pr.margin_cents + pr.entry_value_cents
                         - internal.cost_cents(abs(pr.quantity), pr.mark_px), 0) END AS val_cents,
      CASE WHEN pr.quantity > 0
           THEN internal.proceeds_cents(pr.quantity, pr.mark_px) - pr.cost_basis_cents
           ELSE pr.entry_value_cents - internal.cost_cents(abs(pr.quantity), pr.mark_px) END AS gain_cents
    FROM pos_raw pr
  ),
  agg AS (
    SELECT
      coalesce(sum(val_cents), 0)::bigint AS total_val_cents,
      coalesce(sum(val_cents) FILTER (WHERE quantity > 0), 0)::bigint AS long_val_cents,
      coalesce(sum(margin_cents) FILTER (WHERE quantity < 0), 0)::bigint AS short_margin_cents,
      coalesce(sum(day_chg_cents), 0)::bigint AS total_day_chg_cents,
      coalesce(jsonb_agg(
        jsonb_build_object(
          'symbol', pc.symbol,
          'name', pc.name,
          'kind', pc.kind,
          'price', internal.dec(pc.q_price),
          'price_time', pc.q_price_time,
          'prev_close', internal.dec(pc.q_prev_close),
          'change_pct', internal.change_pct(pc.q_price, pc.q_prev_close),
          'side', CASE WHEN pc.quantity > 0 THEN 'long' ELSE 'short' END,
          'quantity', internal.dec(pc.quantity),
          'avg_cost', internal.dec(round(CASE WHEN pc.quantity > 0
                                              THEN pc.cost_basis_cents / 100.0 / pc.quantity
                                              ELSE pc.entry_value_cents / 100.0 / abs(pc.quantity) END, 8)),
          'cost_basis_cents', pc.cost_basis_cents,
          'entry_value_cents', pc.entry_value_cents,
          'margin_cents', pc.margin_cents,
          'value_cents', pc.val_cents,
          'gain_cents', pc.gain_cents,
          'day_change_cents', pc.day_chg_cents,
          'coverage', CASE WHEN pc.quantity < 0
                           THEN internal.dec(round(
                             (pc.entry_value_cents + pc.margin_cents)::numeric
                             / nullif(internal.cost_cents(abs(pc.quantity), pc.mark_px), 0), 4)) END,
          'opened_at', pc.opened_at,
          'exits', pc.exits_json
        ) ORDER BY pc.symbol
      ), '[]'::jsonb) AS positions_json
    FROM pos_calc pc
  )
  SELECT jsonb_build_object(
    'membership_id', m.id,
    'value_cents', agg.total_val_cents,
    'day_change_cents', agg.total_day_chg_cents,
    'cash_cents', acct.cash_cents,
    'buying_power_cents', greatest(acct.cash_cents - open_res.reserve_cents, 0),
    'invested_cents', agg.long_val_cents + agg.short_margin_cents + open_res.reserve_cents,
    'cap_cents', floor((acct.cash_cents + acct.savings_cents + agg.long_val_cents + agg.short_margin_cents)
                       * m.investing_cap_pct / 100.0)::bigint,
    'controls', jsonb_build_object(
      'trading_enabled', m.trading_enabled,
      'shorting_enabled', m.shorting_enabled,
      'investing_cap_pct', m.investing_cap_pct,
      'frozen', m.frozen
    ),
    'positions', agg.positions_json
  )
  FROM acct, open_res, agg
$$;

-- Streamlined api.instrument --------------------------------------------------
-- Computes buy/short room once and avoids PL/pgSQL exception subtransactions
-- when a side is unavailable.

CREATE OR REPLACE FUNCTION api.instrument(p_family_id uuid, p_symbol text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  i instruments;
  pos positions;
  q quotes;
  v_ref numeric;
  v_room bigint;
  v_price numeric;
  v_qty numeric;
  v_avail numeric;
  v_buy jsonb := NULL;
  v_sell jsonb := NULL;
  v_short jsonb := NULL;
  v_cover jsonb := NULL;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, '')));
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF NOT internal.can_see(p_family_id, me.id, i) THEN
    PERFORM internal.fail('stocks_disabled');
  END IF;

  SELECT * INTO q FROM quotes WHERE instrument_id = i.id;
  SELECT * INTO pos FROM positions WHERE membership_id = me.id AND instrument_id = i.id;
  v_ref := q.price;

  IF me.role = 'kid' AND v_ref IS NOT NULL THEN
    -- Compute buying power, cap, and invested in one pass (instead of 4x).
    WITH acct AS (
      SELECT
        coalesce(max(balance_cents) FILTER (WHERE type = 'cash'), 0)::bigint AS cash_cents,
        coalesce(max(balance_cents) FILTER (WHERE type = 'savings'), 0)::bigint AS savings_cents
      FROM accounts
      WHERE membership_id = me.id AND type IN ('cash', 'savings')
    ),
    open_res AS (
      SELECT coalesce(sum(reserve_cents), 0)::bigint AS reserve_cents
      FROM orders
      WHERE membership_id = me.id AND status = 'open'
    ),
    pos_totals AS (
      SELECT
        coalesce(sum(internal.proceeds_cents(
          p.quantity,
          coalesce(pq.price, p.cost_basis_cents / 100.0 / p.quantity)
        )) FILTER (WHERE p.quantity > 0), 0)::bigint AS long_val_cents,
        coalesce(sum(p.margin_cents) FILTER (WHERE p.quantity < 0), 0)::bigint AS short_margin_cents
      FROM positions p
      LEFT JOIN quotes pq ON pq.instrument_id = p.instrument_id
      WHERE p.membership_id = me.id
    )
    SELECT greatest(least(
      acct.cash_cents - open_res.reserve_cents,
      floor((acct.cash_cents + acct.savings_cents + pos_totals.long_val_cents + pos_totals.short_margin_cents)
            * me.investing_cap_pct / 100.0)::bigint
      - (pos_totals.long_val_cents + pos_totals.short_margin_cents + open_res.reserve_cents)
    ), 0)
    INTO v_room
    FROM acct, open_res, pos_totals;

    v_price := v_ref * 1.05;

    -- Buy max
    IF i.fractionable THEN
      IF v_room >= 100 THEN
        v_buy := jsonb_build_object('amount_cents', least(v_room, 100000000));
      END IF;
    ELSIF v_room > 0 AND v_price > 0 THEN
      v_qty := floor(v_room / (v_price * 100));
      WHILE v_qty > 0 AND internal.reserve_for('buy', 'market', NULL, v_qty, NULL, v_ref) > v_room LOOP
        v_qty := v_qty - 1;
      END LOOP;
      IF v_qty > 0 THEN
        v_buy := jsonb_build_object('quantity', internal.dec(v_qty));
      END IF;
    END IF;

    -- Short max
    IF v_room > 0 AND v_price > 0 THEN
      IF i.kind = 'crypto' THEN
        v_qty := trunc(v_room / (v_price * 100) * 2, 8);
        WHILE v_qty > 0 AND internal.reserve_for('short', 'market', NULL, v_qty, NULL, v_ref) > v_room LOOP
          v_qty := trunc(v_qty * 0.9999, 8);
        END LOOP;
        IF v_qty > 0 AND internal.cost_cents(v_qty, v_ref) >= 100 THEN
          v_short := jsonb_build_object('quantity', internal.dec(v_qty));
        END IF;
      ELSE
        v_qty := floor(v_room / (v_price * 100) * 2);
        WHILE v_qty > 0 AND internal.reserve_for('short', 'market', NULL, v_qty, NULL, v_ref) > v_room LOOP
          v_qty := v_qty - 1;
        END LOOP;
        IF v_qty > 0 THEN
          v_short := jsonb_build_object('quantity', internal.dec(v_qty));
        END IF;
      END IF;
    END IF;

    -- Sell / Cover max (only when the kid holds the matching side)
    IF pos.membership_id IS NOT NULL AND pos.quantity > 0 THEN
      v_avail := abs(pos.quantity) - internal.pending_close_qty(me.id, i.id, 'sell', v_ref);
      v_qty := CASE WHEN NOT i.fractionable THEN floor(v_avail) ELSE v_avail END;
      IF v_qty > 0 THEN
        v_sell := jsonb_build_object('quantity', internal.dec(v_qty));
      END IF;
    ELSIF pos.membership_id IS NOT NULL AND pos.quantity < 0 THEN
      v_avail := abs(pos.quantity) - internal.pending_close_qty(me.id, i.id, 'cover', v_ref);
      v_qty := CASE WHEN i.kind <> 'crypto' OR NOT i.fractionable THEN floor(v_avail) ELSE v_avail END;
      IF v_qty > 0 THEN
        v_cover := jsonb_build_object('quantity', internal.dec(v_qty));
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'symbol', i.symbol, 'name', i.name, 'kind', i.kind,
    'price', internal.dec(q.price), 'price_time', q.price_time,
    'prev_close', internal.dec(q.prev_close), 'change_pct', internal.change_pct(q.price, q.prev_close),
    'exchange', i.exchange, 'fractionable', i.fractionable, 'shortable', i.shortable, 'tradable', i.tradable,
    'position', CASE WHEN pos.membership_id IS NOT NULL THEN internal.position_json(pos) END,
    'open_orders', coalesce((
      SELECT jsonb_agg(internal.order_json(o) ORDER BY o.seq DESC) FROM orders o
      WHERE o.instrument_id = i.id AND o.status = 'open'
        AND (o.membership_id = me.id OR (me.role = 'parent' AND o.family_id = p_family_id))), '[]'::jsonb),
    'watching', EXISTS (SELECT 1 FROM watchlists WHERE membership_id = me.id AND instrument_id = i.id),
    'max', CASE WHEN me.role = 'kid' THEN jsonb_build_object(
      'buy', v_buy, 'sell', v_sell, 'short', v_short, 'cover', v_cover) END);
END $$;

-- Indexed market_search with single LEFT JOIN quotes --------------------------

CREATE OR REPLACE FUNCTION api.market_search(p_family_id uuid, p_query text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_stocks boolean := (SELECT stocks_enabled FROM families WHERE id = p_family_id);
  v_q text := btrim(coalesce(p_query, ''));
  v_like text;
BEGIN
  IF char_length(v_q) > 40 THEN
    PERFORM internal.fail('invalid_input', 'query');
  END IF;

  IF v_q = '' THEN
    RETURN jsonb_build_object('ok', true, 'results', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'symbol', r.symbol, 'name', r.name, 'kind', r.kind,
        'price', internal.dec(r.price), 'price_time', r.price_time,
        'prev_close', internal.dec(r.prev_close), 'change_pct', internal.change_pct(r.price, r.prev_close)
      ) ORDER BY r.popular_rank NULLS LAST, char_length(r.symbol), r.symbol)
      FROM (
        SELECT i.symbol, i.name, i.kind, i.popular_rank, q.price, q.price_time, q.prev_close
        FROM instruments i
        LEFT JOIN quotes q ON q.instrument_id = i.id
        WHERE i.tradable AND i.popular_rank IS NOT NULL AND (i.kind = 'crypto' OR v_stocks)
        ORDER BY i.popular_rank, char_length(i.symbol), i.symbol
        LIMIT 20
      ) r), '[]'::jsonb));
  END IF;

  v_like := replace(replace(replace(lower(v_q), '\', '\\'), '%', '\%'), '_', '\_');
  RETURN jsonb_build_object('ok', true, 'results', coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'symbol', r.symbol, 'name', r.name, 'kind', r.kind,
      'price', internal.dec(r.price), 'price_time', r.price_time,
      'prev_close', internal.dec(r.prev_close), 'change_pct', internal.change_pct(r.price, r.prev_close)
    ) ORDER BY r.rank, r.popular_rank NULLS LAST, char_length(r.symbol), r.symbol)
    FROM (
      SELECT i.symbol, i.name, i.kind, i.popular_rank, q.price, q.price_time, q.prev_close,
             CASE WHEN i.symbol = upper(v_q) THEN 0
                  WHEN i.symbol LIKE upper(v_like) || '%' THEN 1 ELSE 2 END AS rank
      FROM instruments i
      LEFT JOIN quotes q ON q.instrument_id = i.id
      WHERE i.tradable AND (i.kind = 'crypto' OR v_stocks)
        AND (i.symbol LIKE upper(v_like) || '%'
             OR lower(i.name) LIKE v_like || '%'
             OR lower(i.name) LIKE '% ' || v_like || '%')
      ORDER BY rank, i.popular_rank NULLS LAST, char_length(i.symbol), i.symbol
      LIMIT 20
    ) r), '[]'::jsonb));
END $$;

-- Use entries_account_idx (account_id, created_at) ----------------------------

CREATE OR REPLACE FUNCTION internal.trading_net_flow_cents(p_member uuid, p_after timestamptz, p_through timestamptz) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(-sum(e.amount_cents), 0)::bigint
  FROM entries e JOIN transactions t ON t.id = e.transaction_id
  WHERE e.account_id = internal.account_id(p_member, 'cash')
    AND t.kind IN ('trade_buy', 'trade_sell', 'short_open', 'short_cover', 'margin_call', 'position_closeout')
    AND (p_after IS NULL OR e.created_at > p_after) AND e.created_at <= p_through
$$;
