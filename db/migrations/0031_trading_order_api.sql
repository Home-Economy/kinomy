-- 0031 Trading order API: exits on orders, moving orders, server-sized Max,
-- and the unlock token in place of the PIN.
--
-- place_order takes the unlock token (or the PIN, as before), an optional
-- size_pct (Max and the % buttons: the server sizes the order inside the
-- transaction, so it is always accepted), and optional exits for a buy or
-- short. modify_order moves an open limit/stop order and its exits.
-- set_position_exits sets, moves or removes a position's exits.

-- Sizing --------------------------------------------------------------------------------------

-- The largest order of p_pct % that place_order accepts for this side, type
-- and price: dollars for a fractionable buy, else a quantity (whole shares
-- for shorts, covers and non-fractionable stocks). Buys and shorts are
-- limited by buying power and the investing cap, sells and covers by the
-- shares not already promised to other open orders.
CREATE FUNCTION internal.size_for_pct(
  me public.memberships, i public.instruments, pos public.positions, p_side public.order_side,
  p_type public.order_type, p_limit numeric, p_ref numeric, p_pct integer
) RETURNS TABLE (amount_cents bigint, quantity numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
#variable_conflict use_variable
DECLARE
  v_room bigint;
  v_price numeric;
  v_avail numeric;
  q numeric;
BEGIN
  IF p_pct IS NULL OR p_pct < 1 OR p_pct > 100 THEN
    PERFORM internal.fail('invalid_order', 'size_pct is 1 to 100');
  END IF;

  IF p_side IN ('buy', 'short') THEN
    v_room := floor(greatest(least(internal.buying_power_cents(me.id),
                                   internal.cap_cents(me) - internal.invested_cents(me.id)), 0)
                    * p_pct / 100.0)::bigint;
    IF p_side = 'buy' AND i.fractionable THEN
      IF v_room < 100 THEN
        PERFORM internal.fail(CASE WHEN v_room <= 0 THEN 'insufficient_funds' ELSE 'below_minimum' END);
      END IF;
      amount_cents := least(v_room, 100000000);
      RETURN NEXT;
      RETURN;
    END IF;
    v_price := coalesce(p_limit, p_ref * 1.05);
    q := floor(v_room / (v_price * 100) * CASE WHEN p_side = 'short' THEN 2 ELSE 1 END);
    WHILE q > 0 AND internal.reserve_for(p_side, p_type, NULL, q, p_limit, p_ref) > v_room LOOP
      q := q - 1;
    END LOOP;
    IF q <= 0 THEN
      PERFORM internal.fail('insufficient_funds');
    END IF;
  ELSE
    IF pos.membership_id IS NULL OR (p_side = 'sell') <> (pos.quantity > 0) THEN
      PERFORM internal.fail('insufficient_position');
    END IF;
    v_avail := abs(pos.quantity) - internal.pending_close_qty(me.id, i.id, p_side, p_ref);
    IF p_pct = 100 THEN
      q := v_avail;
    ELSE
      q := trunc(v_avail * p_pct / 100.0, 8);
    END IF;
    IF p_side = 'cover' OR NOT i.fractionable THEN
      q := floor(q);
    END IF;
    IF q <= 0 THEN
      PERFORM internal.fail('insufficient_position');
    END IF;
  END IF;
  quantity := q;
  RETURN NEXT;
END $$;

-- Reads ----------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION internal.order_json(o public.orders) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'id', o.id, 'seq', o.seq, 'membership_id', o.membership_id,
    'symbol', i.symbol, 'name', i.name, 'kind', i.kind,
    'side', o.side, 'type', o.type,
    'amount_cents', o.amount_cents, 'quantity', internal.dec(o.quantity),
    'limit_price', internal.dec(o.limit_price), 'stop_price', internal.dec(o.stop_price),
    'status', o.status, 'reserve_cents', o.reserve_cents,
    'placed_at', o.placed_at, 'expires_at', o.expires_at, 'filled_at', o.filled_at,
    'fill_price', internal.dec(o.fill_price), 'fill_quantity', internal.dec(o.fill_quantity),
    'fill_cents', o.fill_cents, 'transaction_id', o.transaction_id, 'cancel_reason', o.cancel_reason,
    'exit_role', o.exit_role, 'oco_group', o.oco_group,
    'take_profit_price', internal.dec(o.entry_take_profit), 'stop_loss_price', internal.dec(o.entry_stop_loss))
  FROM instruments i WHERE i.id = o.instrument_id
$$;

CREATE FUNCTION internal.position_exits_json(p public.positions) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'take_profit', (SELECT jsonb_build_object('order_id', o.id, 'price', internal.dec(o.limit_price))
                    FROM orders o WHERE o.membership_id = p.membership_id AND o.instrument_id = p.instrument_id
                      AND o.exit_role = 'take_profit' AND o.status = 'open' ORDER BY o.seq DESC LIMIT 1),
    'stop_loss', (SELECT jsonb_build_object('order_id', o.id, 'price', internal.dec(o.stop_price))
                  FROM orders o WHERE o.membership_id = p.membership_id AND o.instrument_id = p.instrument_id
                    AND o.exit_role = 'stop_loss' AND o.status = 'open' ORDER BY o.seq DESC LIMIT 1))
$$;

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
    'coverage', CASE WHEN p.quantity < 0 THEN internal.dec(round(internal.coverage_ratio(p, internal.mark_price(p)), 4)) END,
    'opened_at', p.opened_at,
    'exits', internal.position_exits_json(p))
  FROM instruments i WHERE i.id = p.instrument_id
$$;

-- What Max would be right now, as a preview ({amount_cents} or {quantity}),
-- or NULL when the side isn't possible.
CREATE FUNCTION internal.max_preview(
  me public.memberships, i public.instruments, pos public.positions, p_side public.order_side, p_ref numeric
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r record;
BEGIN
  IF p_ref IS NULL THEN
    RETURN NULL;
  END IF;
  SELECT * INTO r FROM internal.size_for_pct(me, i, pos, p_side, 'market', NULL, p_ref, 100);
  RETURN jsonb_strip_nulls(jsonb_build_object('amount_cents', r.amount_cents, 'quantity', internal.dec(r.quantity)));
EXCEPTION WHEN raise_exception THEN
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION api.instrument(p_family_id uuid, p_symbol text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  i instruments;
  pos positions;
  v_ref numeric;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, '')));
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF NOT internal.can_see(p_family_id, me.id, i) THEN
    PERFORM internal.fail('stocks_disabled');
  END IF;
  SELECT * INTO pos FROM positions WHERE membership_id = me.id AND instrument_id = i.id;
  v_ref := internal.last_price(i.id);
  RETURN jsonb_build_object('ok', true) || internal.quote_json(i) || jsonb_build_object(
    'exchange', i.exchange, 'fractionable', i.fractionable, 'shortable', i.shortable, 'tradable', i.tradable,
    'position', CASE WHEN pos.membership_id IS NOT NULL THEN internal.position_json(pos) END,
    'open_orders', coalesce((
      SELECT jsonb_agg(internal.order_json(o) ORDER BY o.seq DESC) FROM orders o
      WHERE o.instrument_id = i.id AND o.status = 'open'
        AND (o.membership_id = me.id OR (me.role = 'parent' AND o.family_id = p_family_id))), '[]'::jsonb),
    'watching', EXISTS (SELECT 1 FROM watchlists WHERE membership_id = me.id AND instrument_id = i.id),
    'max', CASE WHEN me.role = 'kid' THEN jsonb_build_object(
      'buy', internal.max_preview(me, i, pos, 'buy', v_ref),
      'sell', internal.max_preview(me, i, pos, 'sell', v_ref),
      'short', CASE WHEN i.kind <> 'crypto' THEN internal.max_preview(me, i, pos, 'short', v_ref) END,
      'cover', CASE WHEN i.kind <> 'crypto' THEN internal.max_preview(me, i, pos, 'cover', v_ref) END) END);
END $$;

-- Placing ------------------------------------------------------------------------------------

DROP FUNCTION api.place_order(uuid, text, text, text, bigint, text, text, text, text, text);

CREATE FUNCTION api.place_order(
  p_family_id uuid, p_symbol text, p_side text, p_type text, p_amount_cents bigint, p_quantity text,
  p_limit_price text, p_stop_price text, p_pin text, p_idempotency_key text,
  p_unlock_token text, p_size_pct integer, p_take_profit_price text, p_stop_loss_price text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  f families;
  i instruments;
  pos positions;
  o orders;
  v_side order_side;
  v_type order_type;
  v_amount bigint := p_amount_cents;
  v_qty numeric;
  v_limit numeric;
  v_stop numeric;
  v_tp numeric;
  v_sl numeric;
  v_ref numeric;
  v_reserve bigint;
  v_close_qty numeric;
  v_err jsonb;
  v_prev jsonb;
  sz record;
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kid_only');
  END IF;
  IF p_side IS NULL OR p_side NOT IN ('buy', 'sell', 'short', 'cover')
     OR p_type IS NULL OR p_type NOT IN ('market', 'limit', 'stop') THEN
    PERFORM internal.fail('invalid_order');
  END IF;
  v_side := p_side::order_side;
  v_type := p_type::order_type;

  SELECT * INTO f FROM families WHERE id = p_family_id;
  SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, '')));
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  -- A family whose stocks were switched off keeps its positions, sell-only.
  IF i.kind <> 'crypto' AND NOT f.stocks_enabled AND v_side IN ('buy', 'short') THEN
    PERFORM internal.fail('stocks_disabled');
  END IF;
  IF NOT i.tradable THEN
    PERFORM internal.fail('not_tradable');
  END IF;
  IF i.kind = 'crypto' AND v_side IN ('short', 'cover') THEN
    PERFORM internal.fail('crypto_long_only');
  END IF;

  -- Size: dollars (buy/sell only), a quantity, or a % the server sizes below.
  v_qty := internal.parse_decimal(p_quantity, 8);
  IF (v_amount IS NOT NULL)::int + (v_qty IS NOT NULL)::int + (p_size_pct IS NOT NULL)::int <> 1 THEN
    PERFORM internal.fail('invalid_order', 'give an amount, a quantity or a size_pct');
  END IF;
  IF p_size_pct IS NOT NULL AND (p_size_pct < 1 OR p_size_pct > 100) THEN
    PERFORM internal.fail('invalid_order', 'size_pct is 1 to 100');
  END IF;
  IF v_amount IS NOT NULL THEN
    IF v_side NOT IN ('buy', 'sell') THEN
      PERFORM internal.fail('invalid_order', 'shorts and covers are in shares');
    END IF;
    IF v_amount < 100 THEN
      PERFORM internal.fail('below_minimum');
    END IF;
    IF v_amount > 100000000 THEN
      PERFORM internal.fail('invalid_order', 'amount too large');
    END IF;
  END IF;

  v_limit := internal.parse_decimal(p_limit_price, 8);
  v_stop := internal.parse_decimal(p_stop_price, 8);
  IF (v_type = 'market' AND (v_limit IS NOT NULL OR v_stop IS NOT NULL))
     OR (v_type = 'limit' AND (v_limit IS NULL OR v_stop IS NOT NULL))
     OR (v_type = 'stop' AND (v_stop IS NULL OR v_limit IS NOT NULL)) THEN
    PERFORM internal.fail('invalid_order', 'price fields do not match the order type');
  END IF;

  IF v_qty IS NOT NULL THEN
    IF v_side IN ('short', 'cover') THEN
      IF v_qty <> trunc(v_qty) THEN
        PERFORM internal.fail('whole_shares_only');
      END IF;
    ELSIF NOT i.fractionable AND v_qty <> trunc(v_qty) THEN
      PERFORM internal.fail('not_fractionable');
    END IF;
  ELSIF v_amount IS NOT NULL AND NOT i.fractionable THEN
    PERFORM internal.fail('not_fractionable');
  END IF;

  -- Controls. Turning trading off still lets a kid sell and cover.
  IF NOT me.trading_enabled AND v_side IN ('buy', 'short') THEN
    PERFORM internal.fail('trading_disabled');
  END IF;
  IF v_side = 'short' THEN
    IF NOT me.shorting_enabled THEN
      PERFORM internal.fail('shorting_disabled');
    END IF;
    IF NOT i.shortable THEN
      PERFORM internal.fail('not_tradable', 'not shortable');
    END IF;
  END IF;
  IF me.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;

  v_ref := internal.last_price(i.id);
  IF v_ref IS NULL THEN
    PERFORM internal.fail('instrument_not_found', 'no price yet');
  END IF;

  -- Exits to set when it fills: only on an entry, checked against its price.
  v_tp := internal.parse_decimal(p_take_profit_price, 8);
  v_sl := internal.parse_decimal(p_stop_loss_price, 8);
  IF (v_tp IS NOT NULL OR v_sl IS NOT NULL) THEN
    IF v_side NOT IN ('buy', 'short') THEN
      PERFORM internal.fail('invalid_order', 'exits go on a buy or a short');
    END IF;
    PERFORM internal.check_exits(v_side = 'buy', coalesce(v_limit, v_stop, v_ref), v_tp, v_sl);
  END IF;

  v_err := internal.trade_auth(me, p_pin, p_unlock_token);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('place_order', p_family_id::text, i.symbol, p_side, p_type, p_amount_cents::text,
                         v_qty::text, v_limit::text, v_stop::text, p_size_pct::text, v_tp::text, v_sl::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  -- Lock order: position, then Cash (the same order fills use).
  SELECT * INTO pos FROM positions WHERE membership_id = me.id AND instrument_id = i.id FOR UPDATE;
  PERFORM internal.lock_accounts(ARRAY[internal.account_id(me.id, 'cash')]);

  IF p_size_pct IS NOT NULL THEN
    SELECT * INTO sz FROM internal.size_for_pct(me, i, pos, v_side, v_type, v_limit, v_ref, p_size_pct);
    v_amount := sz.amount_cents;
    v_qty := sz.quantity;
  END IF;

  IF v_side = 'buy' AND pos.quantity < 0 THEN
    PERFORM internal.fail('has_short_position');
  END IF;
  IF v_side = 'short' AND pos.quantity > 0 THEN
    PERFORM internal.fail('has_long_position');
  END IF;
  IF v_side IN ('sell', 'cover') THEN
    v_close_qty := coalesce(v_qty, internal.qty_for_cents(v_amount, v_ref));
    IF pos.quantity IS NULL OR (v_side = 'sell' AND pos.quantity < 0) OR (v_side = 'cover' AND pos.quantity > 0)
       OR v_close_qty + internal.pending_close_qty(me.id, i.id, v_side, v_ref) > abs(pos.quantity) THEN
      PERFORM internal.fail('insufficient_position');
    END IF;
  END IF;

  v_reserve := internal.reserve_for(v_side, v_type, v_amount, v_qty, v_limit, v_ref);
  IF v_reserve > 0 THEN
    IF v_reserve > internal.buying_power_cents(me.id) THEN
      PERFORM internal.fail('insufficient_funds');
    END IF;
    PERFORM internal.check_investing_cap(me, v_reserve);
  END IF;

  INSERT INTO orders (family_id, membership_id, instrument_id, side, type, amount_cents, quantity,
                      limit_price, stop_price, reserve_cents, expires_at, entry_take_profit, entry_stop_loss)
  VALUES (p_family_id, me.id, i.id, v_side, v_type, v_amount, v_qty, v_limit, v_stop, v_reserve,
          CASE WHEN v_type <> 'market' THEN now() + interval '30 days' END, v_tp, v_sl)
  RETURNING * INTO o;
  PERFORM internal.orders_signal(o, 'placed');

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'order', internal.order_json(o)));
END $$;

-- Moving -------------------------------------------------------------------------------------

-- Moves an open limit/stop order the kid placed (not an exit: those move
-- with set_position_exits), and the exits it will set when it fills. The
-- client sends the whole new state: a NULL exit means none.
CREATE FUNCTION api.modify_order(
  p_family_id uuid, p_order_id uuid, p_limit_price text, p_stop_price text,
  p_take_profit_price text, p_stop_loss_price text, p_unlock_token text, p_pin text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  o orders;
  v_limit numeric;
  v_stop numeric;
  v_tp numeric;
  v_sl numeric;
  v_ref numeric;
  v_reserve bigint;
  v_err jsonb;
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kid_only');
  END IF;
  SELECT * INTO o FROM orders WHERE id = p_order_id AND family_id = p_family_id AND membership_id = me.id FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('order_not_found');
  END IF;
  IF o.status <> 'open' THEN
    PERFORM internal.fail('order_not_open');
  END IF;
  IF o.exit_role IS NOT NULL OR o.type = 'market' THEN
    PERFORM internal.fail('order_not_modifiable');
  END IF;

  v_limit := internal.parse_decimal(p_limit_price, 8);
  v_stop := internal.parse_decimal(p_stop_price, 8);
  IF (o.type = 'limit' AND (v_limit IS NULL OR v_stop IS NOT NULL))
     OR (o.type = 'stop' AND (v_stop IS NULL OR v_limit IS NOT NULL)) THEN
    PERFORM internal.fail('invalid_order', 'price fields do not match the order type');
  END IF;
  v_tp := internal.parse_decimal(p_take_profit_price, 8);
  v_sl := internal.parse_decimal(p_stop_loss_price, 8);
  IF (v_tp IS NOT NULL OR v_sl IS NOT NULL) THEN
    IF o.side NOT IN ('buy', 'short') THEN
      PERFORM internal.fail('invalid_order', 'exits go on a buy or a short');
    END IF;
    PERFORM internal.check_exits(o.side = 'buy', coalesce(v_limit, v_stop), v_tp, v_sl);
  END IF;

  IF NOT me.trading_enabled AND o.side IN ('buy', 'short') THEN
    PERFORM internal.fail('trading_disabled');
  END IF;
  IF me.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;

  v_err := internal.trade_auth(me, p_pin, p_unlock_token);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;

  PERFORM internal.lock_accounts(ARRAY[internal.account_id(me.id, 'cash')]);
  v_ref := coalesce(internal.last_price(o.instrument_id), coalesce(v_limit, v_stop));
  v_reserve := internal.reserve_for(o.side, o.type, o.amount_cents, o.quantity, v_limit, v_ref);
  IF v_reserve > o.reserve_cents THEN
    IF v_reserve - o.reserve_cents > internal.buying_power_cents(me.id) THEN
      PERFORM internal.fail('insufficient_funds');
    END IF;
    PERFORM internal.check_investing_cap(me, v_reserve - o.reserve_cents);
  END IF;

  UPDATE orders SET limit_price = v_limit, stop_price = v_stop, entry_take_profit = v_tp, entry_stop_loss = v_sl,
    reserve_cents = v_reserve, armed_at = now()
  WHERE id = o.id
  RETURNING * INTO o;
  PERFORM internal.orders_signal(o, 'modified');
  RETURN jsonb_build_object('ok', true, 'order', internal.order_json(o));
END $$;

-- Sets, moves or removes (both NULL) the exits of the kid's position.
-- Removing works while frozen or with trading off; it only lowers risk.
CREATE FUNCTION api.set_position_exits(
  p_family_id uuid, p_symbol text, p_take_profit_price text, p_stop_loss_price text, p_unlock_token text, p_pin text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  i instruments;
  pos positions;
  v_tp numeric;
  v_sl numeric;
  v_err jsonb;
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kid_only');
  END IF;
  SELECT * INTO i FROM instruments WHERE symbol = upper(btrim(coalesce(p_symbol, '')));
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  v_tp := internal.parse_decimal(p_take_profit_price, 8);
  v_sl := internal.parse_decimal(p_stop_loss_price, 8);
  IF (v_tp IS NOT NULL OR v_sl IS NOT NULL) AND me.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;

  v_err := internal.trade_auth(me, p_pin, p_unlock_token);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;

  -- Lock order: the exits, then the position (as fills do).
  PERFORM 1 FROM orders
  WHERE membership_id = me.id AND instrument_id = i.id AND exit_role IS NOT NULL AND status = 'open'
  ORDER BY id FOR UPDATE;
  SELECT * INTO pos FROM positions WHERE membership_id = me.id AND instrument_id = i.id FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('insufficient_position');
  END IF;
  PERFORM internal.check_exits(pos.quantity > 0, internal.last_price(i.id), v_tp, v_sl);
  PERFORM internal.set_exits(me.id, i.id, v_tp, v_sl);
  RETURN jsonb_build_object('ok', true, 'exits', internal.position_exits_json(pos));
END $$;

GRANT EXECUTE ON FUNCTION
  api.place_order(uuid, text, text, text, bigint, text, text, text, text, text, text, integer, text, text),
  api.modify_order(uuid, uuid, text, text, text, text, text, text),
  api.set_position_exits(uuid, text, text, text, text, text) TO kinomy_user;
