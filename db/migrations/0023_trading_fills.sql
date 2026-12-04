-- 0023 Trading: prices in, orders filled.
--
-- The market service only feeds prices: service.ingest_trades stores trades,
-- moves the quote and the feed watermark, then fills whatever those trades
-- trigger, in the same transaction. Every fill locks the order first, then
-- the position, then the accounts (in post_transaction), so a fill happens
-- exactly once and a canceled order never fills.
--
-- The fair-fill rule (internal.fill_price):
--   market: once the feed has passed the moment the order was placed, the
--           last trade at or before that moment, if it is at most 15 s old;
--           otherwise the first trade after it. No one buys at a price they
--           know is old.
--   limit:  the first trade after placement at the limit or better.
--   stop:   the first trade after placement that crosses the stop, at that
--           trade's price.
-- No partial fills.

-- A new trading day rolls the quote's prev_close. Crypto days are UTC days.
CREATE FUNCTION internal.trading_day(p_kind public.instrument_kind, p_t timestamptz) RETURNS date
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_kind = 'crypto' THEN (p_t AT TIME ZONE 'UTC')::date
              ELSE (p_t AT TIME ZONE 'America/New_York')::date END
$$;

CREATE FUNCTION internal.fill_price(o public.orders) RETURNS TABLE (price numeric, price_time timestamptz)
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
    IF FOUND AND o.placed_at - t.tt <= interval '15 seconds' THEN
      price := t.p; price_time := t.tt;
      RETURN NEXT;
      RETURN;
    END IF;
    SELECT tk.price AS p, tk.trade_time AS tt INTO t FROM ticks tk
    WHERE tk.instrument_id = o.instrument_id AND tk.trade_time > o.placed_at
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

CREATE FUNCTION internal.cancel_reason_text(p_reason text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p_reason
    WHEN 'insufficient_funds' THEN 'there wasn''t enough cash'
    WHEN 'insufficient_position' THEN 'you don''t have that many shares'
    WHEN 'has_short_position' THEN 'you have a short open'
    WHEN 'has_long_position' THEN 'you own shares of it'
    WHEN 'trading_disabled' THEN 'trading was turned off'
    WHEN 'margin_call' THEN 'your short was bought back'
    ELSE 'it couldn''t be filled' END
$$;

-- Posts a sale of q from a long position at p and updates the position.
-- The cost basis of what was sold leaves Investing (pro rata, rounding
-- down); the gain comes from the treasury, a loss goes to it.
CREATE FUNCTION internal.post_sell(
  pos public.positions, q numeric, p numeric, p_kind public.txn_kind, p_order_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_symbol text := (SELECT symbol FROM instruments WHERE id = pos.instrument_id);
  v_proceeds bigint := internal.proceeds_cents(q, p);
  v_basis bigint := CASE WHEN q = pos.quantity THEN pos.cost_basis_cents
                         ELSE floor(pos.cost_basis_cents * q / pos.quantity)::bigint END;
  v_accounts uuid[] := '{}';
  v_amounts bigint[] := '{}';
  v_txn uuid;
BEGIN
  IF v_basis <> 0 THEN
    v_accounts := v_accounts || internal.account_id(pos.membership_id, 'investing');
    v_amounts := v_amounts || -v_basis;
  END IF;
  IF v_proceeds <> 0 THEN
    v_accounts := v_accounts || internal.account_id(pos.membership_id, 'cash');
    v_amounts := v_amounts || v_proceeds;
  END IF;
  IF v_proceeds <> v_basis THEN
    v_accounts := v_accounts || internal.treasury_id(pos.family_id);
    v_amounts := v_amounts || (v_basis - v_proceeds);
  END IF;
  IF coalesce(array_length(v_accounts, 1), 0) >= 2 THEN
    v_txn := internal.post_transaction(pos.family_id, p_kind, pos.membership_id, v_symbol, v_accounts, v_amounts,
      jsonb_build_object('order_id', p_order_id, 'symbol', v_symbol, 'side', 'sell',
                         'quantity', internal.dec(q), 'price', internal.dec(p)));
  END IF;

  IF q = pos.quantity THEN
    DELETE FROM positions WHERE membership_id = pos.membership_id AND instrument_id = pos.instrument_id;
  ELSE
    UPDATE positions SET quantity = quantity - q, cost_basis_cents = cost_basis_cents - v_basis, updated_at = now()
    WHERE membership_id = pos.membership_id AND instrument_id = pos.instrument_id;
  END IF;
  RETURN jsonb_build_object('transaction_id', v_txn, 'quantity', q, 'cents', v_proceeds,
    'text', format('sold %s %s for %s', internal.fmt_qty(q), v_symbol, internal.fmt_cents(v_proceeds)));
END $$;

CREATE FUNCTION internal.fill_buy(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  q numeric;
  v_cost bigint;
  v_txn uuid;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id FOR UPDATE;
  IF pos.quantity < 0 THEN
    RETURN jsonb_build_object('cancel', 'has_short_position');
  END IF;
  IF o.amount_cents IS NOT NULL THEN
    q := internal.qty_for_cents(o.amount_cents, p);
    v_cost := o.amount_cents;
  ELSE
    q := o.quantity;
    v_cost := internal.cost_cents(q, p);
  END IF;
  IF q <= 0 OR v_cost <= 0 THEN
    RETURN jsonb_build_object('cancel', 'invalid_order');
  END IF;

  BEGIN
    v_txn := internal.post_transaction(o.family_id, 'trade_buy', o.membership_id, i.symbol,
      ARRAY[internal.account_id(o.membership_id, 'cash'), internal.account_id(o.membership_id, 'investing')],
      ARRAY[-v_cost, v_cost],
      jsonb_build_object('order_id', o.id, 'symbol', i.symbol, 'side', 'buy',
                         'quantity', internal.dec(q), 'price', internal.dec(p)));
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'insufficient_funds' THEN
      RETURN jsonb_build_object('cancel', 'insufficient_funds');
    END IF;
    RAISE;
  END;

  INSERT INTO positions (membership_id, instrument_id, family_id, quantity, cost_basis_cents)
  VALUES (o.membership_id, o.instrument_id, o.family_id, q, v_cost)
  ON CONFLICT (membership_id, instrument_id) DO UPDATE
    SET quantity = positions.quantity + excluded.quantity,
        cost_basis_cents = positions.cost_basis_cents + excluded.cost_basis_cents,
        updated_at = now();

  RETURN jsonb_build_object('transaction_id', v_txn, 'quantity', q, 'cents', v_cost,
    'text', CASE WHEN o.amount_cents IS NOT NULL
      THEN format('bought %s of %s at %s', internal.fmt_cents(v_cost), i.symbol, internal.fmt_price(p))
      ELSE format('bought %s %s for %s', internal.fmt_qty(q), i.symbol, internal.fmt_cents(v_cost)) END);
END $$;

CREATE FUNCTION internal.fill_sell(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  q numeric;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id FOR UPDATE;
  IF NOT FOUND OR pos.quantity <= 0 THEN
    RETURN jsonb_build_object('cancel', 'insufficient_position');
  END IF;
  IF o.quantity IS NOT NULL THEN
    q := o.quantity;
    IF q > pos.quantity THEN
      RETURN jsonb_build_object('cancel', 'insufficient_position');
    END IF;
  ELSE
    q := least(pos.quantity, internal.ceil8(o.amount_cents / 100.0 / p));
  END IF;
  RETURN internal.post_sell(pos, q, p, 'trade_sell', o.id);
END $$;

-- Shorts arrive in 0024.
CREATE FUNCTION internal.fill_short(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql AS $$ BEGIN PERFORM internal.fail('invalid_order'); RETURN NULL; END $$;
CREATE FUNCTION internal.fill_cover(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql AS $$ BEGIN PERFORM internal.fail('invalid_order'); RETURN NULL; END $$;
CREATE FUNCTION internal.margin_check(p_instrument_id uuid) RETURNS integer
LANGUAGE sql AS $$ SELECT 0 $$;

-- Fills one order if its price has arrived: 'filled', 'waiting', 'canceled'
-- (could not be filled), or the order's status if it was already closed.
CREATE FUNCTION internal.try_fill(p_order_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  o orders;
  i instruments;
  kid memberships;
  fp record;
  r jsonb;
  v_text text;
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

  v_text := r ->> 'text';
  PERFORM internal.notify(o.family_id, o.membership_id, 'order_filled', 'Order filled',
    upper(left(v_text, 1)) || substr(v_text, 2),
    jsonb_build_object('order_id', o.id, 'transaction_id', o.transaction_id));
  PERFORM internal.notify_parents(o.family_id, 'kid_order_filled', 'Trade',
    format('%s %s', kid.display_name, v_text),
    jsonb_build_object('order_id', o.id, 'membership_id', o.membership_id));
  RETURN 'filled';
END $$;

-- Every open order on an instrument gets a chance to fill (oldest first,
-- each in its own subtransaction so one failure can't block the rest), then
-- shorts on it are margin-checked.
CREATE FUNCTION internal.process_instrument(p_instrument_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_id uuid;
  v text;
  v_filled integer := 0;
  v_canceled integer := 0;
BEGIN
  FOR v_id IN
    SELECT id FROM orders WHERE instrument_id = p_instrument_id AND status = 'open' ORDER BY placed_at, seq
  LOOP
    BEGIN
      v := internal.try_fill(v_id);
      IF v = 'filled' THEN
        v_filled := v_filled + 1;
      ELSIF v = 'canceled' THEN
        v_canceled := v_canceled + 1;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'try_fill % failed: %', v_id, SQLERRM;
    END;
  END LOOP;
  RETURN jsonb_build_object('filled', v_filled, 'canceled', v_canceled,
                            'margin_calls', internal.margin_check(p_instrument_id));
END $$;

-- Service functions (market service only) --------------------------------------------------

-- A batch of trades for one symbol (prices and sizes as decimals, times in
-- feed time). Stores them, moves the quote and the feed watermark forward,
-- then fills what they trigger.
CREATE FUNCTION service.ingest_trades(
  p_symbol text, p_prices numeric[], p_times timestamptz[], p_sizes numeric[], p_source text DEFAULT 'stream'
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  i instruments;
  q quotes;
  v_n integer := coalesce(array_length(p_prices, 1), 0);
  v_price numeric;
  v_time timestamptz;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = p_symbol;
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF v_n = 0 OR v_n <> coalesce(array_length(p_times, 1), 0)
     OR (p_sizes IS NOT NULL AND coalesce(array_length(p_sizes, 1), 0) <> v_n)
     OR EXISTS (SELECT 1 FROM unnest(p_prices) x WHERE x IS NULL OR x <= 0)
     OR EXISTS (SELECT 1 FROM unnest(p_times) x WHERE x IS NULL) THEN
    PERFORM internal.fail('invalid_input', 'trades');
  END IF;

  INSERT INTO ticks (instrument_id, price, size, trade_time, source)
  SELECT i.id, p_prices[k], p_sizes[k], p_times[k], coalesce(p_source, 'stream')
  FROM generate_subscripts(p_prices, 1) k;

  SELECT p_prices[k], p_times[k] INTO v_price, v_time
  FROM generate_subscripts(p_prices, 1) k ORDER BY p_times[k] DESC, k DESC LIMIT 1;

  SELECT * INTO q FROM quotes WHERE instrument_id = i.id FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO quotes (instrument_id, price, price_time) VALUES (i.id, v_price, v_time)
    ON CONFLICT (instrument_id) DO NOTHING;
  ELSIF v_time >= q.price_time THEN
    UPDATE quotes SET price = v_price, price_time = v_time, updated_at = now(),
      prev_close = CASE WHEN internal.trading_day(i.kind, v_time) > internal.trading_day(i.kind, q.price_time)
                        THEN q.price ELSE q.prev_close END
    WHERE instrument_id = i.id;
  END IF;

  INSERT INTO feed_watermarks (feed, through) VALUES (i.feed, v_time)
  ON CONFLICT (feed) DO UPDATE SET through = greatest(feed_watermarks.through, excluded.through);

  RETURN internal.process_instrument(i.id);
END $$;

-- The feed is alive through p_through even without trades: market orders
-- waiting for the watermark can fill.
CREATE FUNCTION service.feed_heartbeat(p_feed text, p_through timestamptz) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_id uuid;
BEGIN
  IF p_feed NOT IN ('alpaca', 'coinbase') OR p_through IS NULL THEN
    PERFORM internal.fail('invalid_input', 'feed');
  END IF;
  INSERT INTO feed_watermarks (feed, through) VALUES (p_feed, p_through)
  ON CONFLICT (feed) DO UPDATE SET through = greatest(feed_watermarks.through, excluded.through);
  FOR v_id IN
    SELECT o.id FROM orders o JOIN instruments i ON i.id = o.instrument_id
    WHERE o.status = 'open' AND o.type = 'market' AND i.feed = p_feed
    ORDER BY o.placed_at, o.seq
  LOOP
    BEGIN
      PERFORM internal.try_fill(v_id);
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'try_fill % failed: %', v_id, SQLERRM;
    END;
  END LOOP;
END $$;

-- A new order the service heard about on kinomy_orders.
CREATE FUNCTION service.try_fill_order(p_order_id uuid) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object('status', internal.try_fill(p_order_id))
$$;

GRANT EXECUTE ON FUNCTION
  service.ingest_trades(text, numeric[], timestamptz[], numeric[], text),
  service.feed_heartbeat(text, timestamptz),
  service.try_fill_order(uuid) TO kinomy_service;
