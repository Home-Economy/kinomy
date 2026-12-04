-- 0025 Trading: parent controls, splits, close-outs, kid removal and expiry.

-- Parent controls -----------------------------------------------------------------------------

-- NULLs keep the current value. Turning trading off cancels the kid's open
-- buy and short orders; selling and covering stay allowed. Turning shorting
-- off blocks new shorts only.
CREATE FUNCTION api.set_trading_controls(
  p_family_id uuid, p_kid_id uuid, p_trading_enabled boolean, p_shorting_enabled boolean, p_investing_cap_pct integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
  v_new memberships;
  v_order uuid;
  v_canceled integer := 0;
BEGIN
  IF p_investing_cap_pct IS NOT NULL AND p_investing_cap_pct NOT BETWEEN 0 AND 100 THEN
    PERFORM internal.fail('invalid_input', 'investing_cap_pct');
  END IF;
  UPDATE memberships SET
    trading_enabled = coalesce(p_trading_enabled, trading_enabled),
    shorting_enabled = coalesce(p_shorting_enabled, shorting_enabled),
    investing_cap_pct = coalesce(p_investing_cap_pct, investing_cap_pct)
  WHERE id = kid.id
  RETURNING * INTO v_new;

  IF kid.trading_enabled AND NOT v_new.trading_enabled THEN
    FOR v_order IN
      SELECT id FROM orders WHERE membership_id = kid.id AND status = 'open' AND side IN ('buy', 'short')
      ORDER BY id FOR UPDATE
    LOOP
      PERFORM internal.close_order(v_order, 'canceled', 'trading_disabled');
      v_canceled := v_canceled + 1;
    END LOOP;
    PERFORM internal.notify(p_family_id, kid.id, 'trading_disabled', 'Trading turned off',
      format('%s turned trading off. You can still sell what you own.', me.display_name));
  ELSIF NOT kid.trading_enabled AND v_new.trading_enabled THEN
    PERFORM internal.notify(p_family_id, kid.id, 'trading_enabled', 'Trading turned on',
      format('%s turned trading on.', me.display_name));
  END IF;

  RETURN jsonb_build_object('ok', true, 'canceled', v_canceled, 'controls', jsonb_build_object(
    'trading_enabled', v_new.trading_enabled, 'shorting_enabled', v_new.shorting_enabled,
    'investing_cap_pct', v_new.investing_cap_pct));
END $$;

GRANT EXECUTE ON FUNCTION api.set_trading_controls(uuid, uuid, boolean, boolean, integer) TO kinomy_user;

-- Closing positions ----------------------------------------------------------------------------

-- Closes one position completely at p (sell a long, cover a short).
CREATE FUNCTION internal.close_position(pos public.positions, p numeric, p_kind public.txn_kind) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF pos.quantity > 0 THEN
    RETURN internal.post_sell(pos, pos.quantity, p, p_kind, NULL);
  END IF;
  RETURN internal.close_short(pos, abs(pos.quantity), p, p_kind, NULL);
END $$;

-- A kid leaving: open orders canceled, every position closed at its last
-- price (or what was paid, if it never got a quote).
CREATE FUNCTION internal.close_out_member(p_member uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_order uuid;
  pos positions;
BEGIN
  FOR v_order IN SELECT id FROM orders WHERE membership_id = p_member AND status = 'open' ORDER BY id FOR UPDATE LOOP
    PERFORM internal.close_order(v_order, 'canceled', 'member_removed');
  END LOOP;
  FOR pos IN SELECT * FROM positions WHERE membership_id = p_member ORDER BY instrument_id FOR UPDATE LOOP
    PERFORM internal.close_position(pos, internal.mark_price(pos), 'position_closeout');
  END LOOP;
END $$;

-- Delisted or no longer tradable: every position closed at the last price,
-- open orders canceled, the instrument marked not tradable.
CREATE FUNCTION service.close_out_instrument(p_symbol text, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  i instruments;
  v_price numeric;
  v_order orders;
  pos positions;
  v_canceled integer := 0;
  v_closed integer := 0;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = p_symbol FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  v_price := internal.last_price(i.id);
  IF v_price IS NULL THEN
    PERFORM internal.fail('no_price');
  END IF;

  FOR v_order IN SELECT * FROM orders WHERE instrument_id = i.id AND status = 'open' ORDER BY id FOR UPDATE LOOP
    PERFORM internal.close_order(v_order.id, 'canceled', coalesce(p_reason, 'not_tradable'));
    PERFORM internal.notify(v_order.family_id, v_order.membership_id, 'order_canceled', 'Order canceled',
      format('Your order for %s was canceled because it can no longer be traded.', i.symbol),
      jsonb_build_object('order_id', v_order.id));
    v_canceled := v_canceled + 1;
  END LOOP;

  FOR pos IN SELECT * FROM positions WHERE instrument_id = i.id ORDER BY membership_id FOR UPDATE LOOP
    PERFORM internal.close_position(pos, v_price, 'position_closeout');
    PERFORM internal.notify(pos.family_id, pos.membership_id, 'position_closed', 'Position closed',
      format('%s can no longer be traded, so your position was closed at %s.', i.symbol, internal.fmt_price(v_price)),
      jsonb_build_object('symbol', i.symbol));
    v_closed := v_closed + 1;
  END LOOP;

  UPDATE instruments SET tradable = false, updated_at = now() WHERE id = i.id;
  RETURN jsonb_build_object('ok', true, 'closed', v_closed, 'canceled', v_canceled);
END $$;

-- Splits -----------------------------------------------------------------------------------------

-- Applies a split once (ratio = new shares per old share; 4 for 4-for-1,
-- 0.25 for 1-for-4). Quantities scale, money (basis, entry value, margin)
-- does not; open limit/stop prices scale the other way; trades from before
-- the split are dropped so fills never use an unadjusted price.
CREATE FUNCTION service.apply_split(p_symbol text, p_ex_date date, p_ratio numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  i instruments;
  pos positions;
  q quotes;
  v_start timestamptz := p_ex_date::timestamp AT TIME ZONE 'America/New_York';
  v_ratio_text text;
  v_n integer := 0;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = p_symbol;
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF p_ratio IS NULL OR p_ratio <= 0 OR p_ratio = 1 OR p_ex_date IS NULL THEN
    PERFORM internal.fail('invalid_input', 'ratio');
  END IF;
  INSERT INTO splits_applied (instrument_id, ex_date, ratio) VALUES (i.id, p_ex_date, p_ratio)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', true, 'applied', false);
  END IF;
  v_ratio_text := CASE WHEN p_ratio > 1 THEN trim_scale(p_ratio)::text || '-for-1'
                       ELSE '1-for-' || trim_scale(round(1 / p_ratio, 4))::text END;

  -- Orders before positions (the lock order fills use).
  UPDATE orders SET
    quantity = CASE WHEN quantity IS NOT NULL THEN greatest(trunc(quantity * p_ratio, 8), 0.00000001) END,
    limit_price = round(limit_price / p_ratio, 8),
    stop_price = round(stop_price / p_ratio, 8)
  WHERE id IN (SELECT id FROM orders WHERE instrument_id = i.id AND status = 'open' ORDER BY id FOR UPDATE);

  FOR pos IN SELECT * FROM positions WHERE instrument_id = i.id ORDER BY membership_id FOR UPDATE LOOP
    UPDATE positions
    SET quantity = sign(quantity) * greatest(trunc(abs(quantity) * p_ratio, 8), 0.00000001), updated_at = now()
    WHERE membership_id = pos.membership_id AND instrument_id = i.id
    RETURNING * INTO pos;
    PERFORM internal.notify(pos.family_id, pos.membership_id, 'split', 'Stock split',
      format('%s split %s. You now have %s %s.', i.symbol, v_ratio_text, internal.fmt_qty(abs(pos.quantity)),
             CASE WHEN abs(pos.quantity) = 1 THEN 'share' ELSE 'shares' END),
      jsonb_build_object('symbol', i.symbol, 'ratio', trim_scale(p_ratio)::text));
    v_n := v_n + 1;
  END LOOP;

  DELETE FROM ticks WHERE instrument_id = i.id AND trade_time < v_start;
  SELECT * INTO q FROM quotes WHERE instrument_id = i.id FOR UPDATE;
  IF FOUND THEN
    UPDATE quotes SET
      price = CASE WHEN q.price_time < v_start THEN round(q.price / p_ratio, 8) ELSE q.price END,
      prev_close = CASE WHEN internal.trading_day(i.kind, q.price_time) <= p_ex_date
                        THEN round(q.prev_close / p_ratio, 8) ELSE q.prev_close END,
      updated_at = now()
    WHERE instrument_id = i.id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'applied', true, 'positions', v_n);
END $$;

GRANT EXECUTE ON FUNCTION
  service.close_out_instrument(text, text),
  service.apply_split(text, date, numeric) TO kinomy_service;

-- Order expiry ----------------------------------------------------------------------------------

CREATE FUNCTION internal.expire_orders(p_now timestamptz) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  o orders;
  v_n integer := 0;
BEGIN
  FOR o IN
    SELECT * FROM orders WHERE status = 'open' AND expires_at <= p_now ORDER BY id FOR UPDATE SKIP LOCKED
  LOOP
    PERFORM internal.close_order(o.id, 'expired', 'expired');
    PERFORM internal.notify(o.family_id, o.membership_id, 'order_expired', 'Order expired',
      format('Your %s order for %s expired after 30 days.', o.type,
             (SELECT symbol FROM instruments WHERE id = o.instrument_id)),
      jsonb_build_object('order_id', o.id));
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $$;

-- Same as 0017, plus order expiry and pruning old trades.
CREATE OR REPLACE FUNCTION internal.run_jobs(p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r jsonb;
BEGIN
  r := jsonb_build_object(
    'chores_created', internal.generate_chore_occurrences(p_now),
    'chores_expired', internal.expire_chores(p_now),
    'allowances_paid', internal.run_allowances(p_now),
    'interest_days', internal.accrue_interest(p_now),
    'interest_months', internal.pay_interest(p_now),
    'store_requests_expired', internal.expire_store_requests(p_now),
    'orders_expired', internal.expire_orders(p_now));
  DELETE FROM idempotency_keys WHERE created_at < p_now - interval '30 days';
  DELETE FROM invites WHERE redeemed_at IS NULL AND expires_at < p_now - interval '1 day';
  DELETE FROM kid_login_codes WHERE expires_at < p_now - interval '1 day';
  DELETE FROM pay_codes WHERE sale_id IS NULL AND expires_at < p_now - interval '1 day';
  UPDATE web_login_requests SET status = 'expired' WHERE status IN ('pending', 'approved') AND expires_at < p_now;
  -- Fills price from trades at or after placement; a day of history is plenty.
  DELETE FROM ticks WHERE trade_time < p_now - interval '2 days';
  RETURN r;
END $$;

-- Removing a kid ---------------------------------------------------------------------------------

-- Same as 0007, but open orders are canceled and positions closed first, so
-- the sweep returns everything to the treasury; trading data is deleted.
CREATE OR REPLACE FUNCTION internal.remove_kid(p_kid public.memberships, p_by uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_accounts uuid[];
  v_amounts bigint[];
  v_total bigint;
  v_photos text[];
  v_last boolean;
BEGIN
  PERFORM internal.close_out_member(p_kid.id);

  -- Sweep non-zero balances to the treasury in one transaction.
  PERFORM internal.lock_accounts(ARRAY(SELECT id FROM accounts WHERE membership_id = p_kid.id));
  SELECT array_agg(id), array_agg(-balance_cents), sum(balance_cents)
  INTO v_accounts, v_amounts, v_total
  FROM accounts WHERE membership_id = p_kid.id AND balance_cents <> 0;
  IF v_total > 0 THEN
    PERFORM internal.post_transaction(p_kid.family_id, 'member_removal', p_by, NULL,
      v_accounts || internal.treasury_id(p_kid.family_id), v_amounts || v_total);
  END IF;
  UPDATE accounts SET closed_at = now() WHERE membership_id = p_kid.id;

  -- Open business.
  UPDATE money_requests SET status = 'canceled', resolved_at = now()
  WHERE status = 'pending' AND (requester_id = p_kid.id OR payer_id = p_kid.id);
  UPDATE chores SET active = false WHERE assignee_id = p_kid.id;
  UPDATE chore_occurrences SET status = 'canceled'
  WHERE assignee_id = p_kid.id AND status IN ('open', 'claimed', 'submitted', 'sent_back');

  -- Personal data.
  SELECT array_agg(photo_path) INTO v_photos FROM chore_occurrences WHERE assignee_id = p_kid.id AND photo_path IS NOT NULL;
  UPDATE chore_occurrences SET photo_path = NULL, submit_note = NULL WHERE assignee_id = p_kid.id;
  DELETE FROM allowances WHERE kid_id = p_kid.id;
  DELETE FROM member_pins WHERE membership_id = p_kid.id;
  DELETE FROM notifications WHERE recipient_id = p_kid.id;
  DELETE FROM watchlists WHERE membership_id = p_kid.id;
  DELETE FROM portfolio_snapshots WHERE membership_id = p_kid.id;
  UPDATE memberships SET
    status = 'removed', user_id = NULL, removed_at = now(), frozen = false, daily_send_limit_cents = NULL,
    display_name = 'Removed member', handle = 'removed_' || substr(md5(id::text), 1, 12)
  WHERE id = p_kid.id;

  -- If this was their only family, the login goes too.
  v_last := NOT EXISTS (SELECT 1 FROM memberships WHERE user_id = p_kid.user_id AND status = 'active');
  IF v_last THEN
    DELETE FROM chart_drawings WHERE user_id = p_kid.user_id;
    DELETE FROM desk_layouts WHERE user_id = p_kid.user_id;
    DELETE FROM users WHERE id = p_kid.user_id;
  END IF;

  RETURN jsonb_build_object('ok', true, 'user_id', p_kid.user_id, 'delete_login', v_last,
                            'photo_paths', to_jsonb(coalesce(v_photos, '{}')));
END $$;
