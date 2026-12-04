-- 0022 Trading: placing and canceling orders.
--
-- Placing follows 0004: who -> validate -> PIN (wrong PIN returned) ->
-- idempotency -> lock, check, insert, notify. An order moves no money: buys
-- and shorts reserve buying power, fills (0023-0024) post to the ledger.
-- The market service LISTENs on kinomy_orders to pick new orders up at once.

-- A positive decimal from the API's string form ("0.12345678"), or invalid_order.
CREATE FUNCTION internal.parse_decimal(p text, p_scale integer) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v numeric;
BEGIN
  IF p IS NULL THEN
    RETURN NULL;
  END IF;
  IF btrim(p) !~ '^[0-9]{1,12}(\.[0-9]+)?$' THEN
    PERFORM internal.fail('invalid_order', 'not a decimal');
  END IF;
  v := btrim(p)::numeric;
  IF v <= 0 OR v <> round(v, p_scale) THEN
    PERFORM internal.fail('invalid_order', format('must be positive with at most %s decimal places', p_scale));
  END IF;
  RETURN v;
END $$;

CREATE FUNCTION internal.order_json(o public.orders) RETURNS jsonb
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
    'fill_cents', o.fill_cents, 'transaction_id', o.transaction_id, 'cancel_reason', o.cancel_reason)
  FROM instruments i WHERE i.id = o.instrument_id
$$;

CREATE FUNCTION internal.orders_signal(o public.orders, p_action text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT pg_notify('kinomy_orders', json_build_object(
    'order_id', o.id, 'instrument_id', o.instrument_id, 'action', p_action)::text)
$$;

-- How much of a position is already promised to open sell/cover orders.
CREATE FUNCTION internal.pending_close_qty(p_member uuid, p_instrument uuid, p_side public.order_side, p_ref numeric)
RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(sum(coalesce(quantity, internal.qty_for_cents(amount_cents, p_ref))), 0)
  FROM orders WHERE membership_id = p_member AND instrument_id = p_instrument AND side = p_side AND status = 'open'
$$;

CREATE FUNCTION api.place_order(
  p_family_id uuid, p_symbol text, p_side text, p_type text, p_amount_cents bigint, p_quantity text,
  p_limit_price text, p_stop_price text, p_pin text, p_idempotency_key text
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
  v_qty numeric;
  v_limit numeric;
  v_stop numeric;
  v_ref numeric;
  v_reserve bigint;
  v_close_qty numeric;
  v_err jsonb;
  v_prev jsonb;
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

  -- Size: dollars (buy/sell only) or a quantity, never both.
  v_qty := internal.parse_decimal(p_quantity, 8);
  IF (p_amount_cents IS NULL) = (v_qty IS NULL) THEN
    PERFORM internal.fail('invalid_order', 'give an amount or a quantity');
  END IF;
  IF p_amount_cents IS NOT NULL THEN
    IF v_side NOT IN ('buy', 'sell') THEN
      PERFORM internal.fail('invalid_order', 'shorts and covers are in shares');
    END IF;
    IF p_amount_cents < 100 THEN
      PERFORM internal.fail('below_minimum');
    END IF;
    IF p_amount_cents > 100000000 THEN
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

  IF v_side IN ('short', 'cover') THEN
    IF v_qty <> trunc(v_qty) THEN
      PERFORM internal.fail('whole_shares_only');
    END IF;
  ELSIF NOT i.fractionable AND (v_qty IS NULL OR v_qty <> trunc(v_qty)) THEN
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

  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('place_order', p_family_id::text, i.symbol, p_side, p_type, p_amount_cents::text,
                         v_qty::text, v_limit::text, v_stop::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  -- Lock order: position, then Cash (the same order fills use).
  SELECT * INTO pos FROM positions WHERE membership_id = me.id AND instrument_id = i.id FOR UPDATE;
  PERFORM internal.lock_accounts(ARRAY[internal.account_id(me.id, 'cash')]);

  IF v_side = 'buy' AND pos.quantity < 0 THEN
    PERFORM internal.fail('has_short_position');
  END IF;
  IF v_side = 'short' AND pos.quantity > 0 THEN
    PERFORM internal.fail('has_long_position');
  END IF;
  IF v_side IN ('sell', 'cover') THEN
    v_close_qty := coalesce(v_qty, internal.qty_for_cents(p_amount_cents, v_ref));
    IF pos.quantity IS NULL OR (v_side = 'sell' AND pos.quantity < 0) OR (v_side = 'cover' AND pos.quantity > 0)
       OR v_close_qty + internal.pending_close_qty(me.id, i.id, v_side, v_ref) > abs(pos.quantity) THEN
      PERFORM internal.fail('insufficient_position');
    END IF;
  END IF;

  v_reserve := internal.reserve_for(v_side, v_type, p_amount_cents, v_qty, v_limit, v_ref);
  IF v_reserve > 0 THEN
    IF v_reserve > internal.buying_power_cents(me.id) THEN
      PERFORM internal.fail('insufficient_funds');
    END IF;
    PERFORM internal.check_investing_cap(me, v_reserve);
  END IF;

  INSERT INTO orders (family_id, membership_id, instrument_id, side, type, amount_cents, quantity,
                      limit_price, stop_price, reserve_cents, expires_at)
  VALUES (p_family_id, me.id, i.id, v_side, v_type, p_amount_cents, v_qty, v_limit, v_stop, v_reserve,
          CASE WHEN v_type <> 'market' THEN now() + interval '30 days' END)
  RETURNING * INTO o;
  PERFORM internal.orders_signal(o, 'placed');

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'order', internal.order_json(o)));
END $$;

-- Closes an open order without a fill (cancel, expiry, controls). Caller
-- holds the order's row lock.
CREATE FUNCTION internal.close_order(p_order_id uuid, p_status public.order_status, p_reason text) RETURNS public.orders
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE o orders;
BEGIN
  UPDATE orders SET status = p_status, cancel_reason = p_reason, reserve_cents = 0, closed_at = now()
  WHERE id = p_order_id AND status = 'open'
  RETURNING * INTO o;
  IF FOUND THEN
    PERFORM internal.orders_signal(o, p_status::text);
  END IF;
  RETURN o;
END $$;

-- A kid cancels their own open order; a parent cancels any kid's. No PIN.
CREATE FUNCTION api.cancel_order(p_family_id uuid, p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  o orders;
BEGIN
  SELECT * INTO o FROM orders WHERE id = p_order_id AND family_id = p_family_id FOR UPDATE;
  IF NOT FOUND OR (me.role = 'kid' AND o.membership_id <> me.id) THEN
    PERFORM internal.fail('order_not_found');
  END IF;
  IF o.status <> 'open' THEN
    PERFORM internal.fail('order_not_open');
  END IF;
  o := internal.close_order(o.id, 'canceled', CASE WHEN me.role = 'kid' THEN 'canceled' ELSE 'canceled_by_parent' END);
  IF me.role = 'parent' THEN
    PERFORM internal.notify(p_family_id, o.membership_id, 'order_canceled', 'Order canceled',
      format('%s canceled your order for %s.', me.display_name, (SELECT symbol FROM instruments WHERE id = o.instrument_id)),
      jsonb_build_object('order_id', o.id));
  END IF;
  RETURN jsonb_build_object('ok', true, 'order', internal.order_json(o));
END $$;

GRANT EXECUTE ON FUNCTION
  api.place_order(uuid, text, text, text, bigint, text, text, text, text, text),
  api.cancel_order(uuid, uuid) TO kinomy_user;
