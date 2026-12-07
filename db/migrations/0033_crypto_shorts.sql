-- 0033 Crypto can be shorted. Same rules as stock shorts (50% margin, bought
-- back automatically below 120% coverage) with two differences: crypto shorts
-- and covers can be fractional (8 decimals) like crypto buys, and a crypto
-- short must be worth at least $1. Stock shorts stay whole shares. Margin
-- checks already run on every ingested trade, so they work 24/7 for coins.

UPDATE public.instruments SET shortable = true WHERE kind = 'crypto';

CREATE OR REPLACE FUNCTION internal.size_for_pct(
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
    IF p_side = 'short' AND i.kind = 'crypto' THEN
      -- Fractional: shrink by 0.01% steps until the margin fits (cents rounding).
      q := trunc(v_room / (v_price * 100) * 2, 8);
      WHILE q > 0 AND internal.reserve_for(p_side, p_type, NULL, q, p_limit, p_ref) > v_room LOOP
        q := trunc(q * 0.9999, 8);
      END LOOP;
      IF q > 0 AND internal.cost_cents(q, coalesce(p_limit, p_ref)) < 100 THEN
        PERFORM internal.fail('below_minimum');
      END IF;
    ELSE
      q := floor(v_room / (v_price * 100) * CASE WHEN p_side = 'short' THEN 2 ELSE 1 END);
      WHILE q > 0 AND internal.reserve_for(p_side, p_type, NULL, q, p_limit, p_ref) > v_room LOOP
        q := q - 1;
      END LOOP;
    END IF;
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
    IF (p_side = 'cover' AND i.kind <> 'crypto') OR NOT i.fractionable THEN
      q := floor(q);
    END IF;
    IF q <= 0 THEN
      PERFORM internal.fail('insufficient_position');
    END IF;
  END IF;
  quantity := q;
  RETURN NEXT;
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
      'short', internal.max_preview(me, i, pos, 'short', v_ref),
      'cover', internal.max_preview(me, i, pos, 'cover', v_ref)) END);
END $$;

-- Placing ------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION api.place_order(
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
    IF v_side IN ('short', 'cover') AND i.kind <> 'crypto' THEN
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
  IF v_side = 'short' AND i.kind = 'crypto' AND v_qty IS NOT NULL
     AND internal.cost_cents(v_qty, coalesce(v_limit, v_stop, v_ref)) < 100 THEN
    PERFORM internal.fail('below_minimum');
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
