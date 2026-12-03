-- 0017 Register: QR pay codes, NFC cards, register charges, store requests,
-- plus verify_pin (leaving the register), request expiry and home additions.

-- Helpers -----------------------------------------------------------------------

-- The register's cart. With items: any active item; the total must equal
-- p_amount_cents (what the register showed), else price_changed. Without
-- items: one keypad line for p_amount_cents.
-- Returns {lines: [{item_id, name, emoji, unit_price_cents, quantity}], total_cents}.
CREATE FUNCTION internal.register_lines(
  p_family_id uuid, p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint, p_note text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_n integer := coalesce(array_length(p_item_ids, 1), 0);
  v_lines jsonb;
  v_total bigint;
BEGIN
  IF v_n = 0 THEN
    RETURN jsonb_build_object(
      'lines', jsonb_build_array(jsonb_build_object('item_id', NULL,
        'name', coalesce(internal.clean_memo(p_note), 'Store'), 'emoji', NULL,
        'unit_price_cents', internal.require_amount(p_amount_cents), 'quantity', 1)),
      'total_cents', p_amount_cents);
  END IF;
  IF v_n > 50 OR v_n <> coalesce(array_length(p_quantities, 1), 0)
     OR EXISTS (SELECT 1 FROM unnest(p_quantities) q WHERE q IS NULL OR q NOT BETWEEN 1 AND 99) THEN
    PERFORM internal.fail('invalid_input', 'cart');
  END IF;
  IF (SELECT count(*) FROM store_items i
      WHERE i.id = ANY (p_item_ids) AND i.family_id = p_family_id AND i.archived_at IS NULL)
     <> (SELECT count(DISTINCT x) FROM unnest(p_item_ids) x) THEN
    PERFORM internal.fail('item_not_found');
  END IF;
  SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.name, 'emoji', i.emoji,
           'unit_price_cents', i.price_cents, 'quantity', c.qty) ORDER BY c.pos),
         sum(i.price_cents * c.qty)
  INTO v_lines, v_total
  FROM unnest(p_item_ids, p_quantities) WITH ORDINALITY AS c(item_id, qty, pos)
  JOIN store_items i ON i.id = c.item_id;
  IF v_total IS DISTINCT FROM p_amount_cents THEN
    PERFORM internal.fail('price_changed');
  END IF;
  RETURN jsonb_build_object('lines', v_lines, 'total_cents', v_total);
END $$;

-- Inserts a register sale and its lines.
CREATE FUNCTION internal.new_register_sale(
  p_parent public.memberships, p_kid_id uuid, p_cart jsonb, p_note text,
  p_method public.store_method, p_status public.store_sale_status, p_expires_at timestamptz DEFAULT NULL,
  p_card_id uuid DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sale uuid;
BEGIN
  INSERT INTO store_sales (family_id, kid_id, channel, method, status, total_cents, note, created_by, expires_at, card_id)
  VALUES (p_parent.family_id, p_kid_id, 'register', p_method, p_status, (p_cart ->> 'total_cents')::bigint,
    internal.clean_memo(p_note), p_parent.id, p_expires_at, p_card_id)
  RETURNING id INTO v_sale;
  INSERT INTO store_sale_lines (sale_id, item_id, name, emoji, unit_price_cents, quantity)
  SELECT v_sale, (l ->> 'item_id')::uuid, l ->> 'name', l ->> 'emoji',
         (l ->> 'unit_price_cents')::bigint, (l ->> 'quantity')::integer
  FROM jsonb_array_elements(p_cart -> 'lines') l;
  RETURN v_sale;
END $$;

CREATE FUNCTION internal.cart_fingerprint(p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint, p_note text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT coalesce(array_to_string(p_item_ids, ','), '') || '|' || coalesce(array_to_string(p_quantities, ','), '')
         || '|' || coalesce(p_amount_cents::text, '') || '|' || coalesce(p_note, '')
$$;

-- Tells the kid what they paid at the register.
CREATE FUNCTION internal.notify_register_receipt(p_sale_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE s store_sales;
BEGIN
  SELECT * INTO s FROM store_sales WHERE id = p_sale_id;
  PERFORM internal.notify(s.family_id, s.kid_id, 'store_receipt', 'Store purchase',
    format('%s for %s', internal.sale_memo(s.id), internal.fmt_cents(s.total_cents)),
    jsonb_build_object('sale_id', s.id, 'transaction_id', s.transaction_id));
END $$;

-- "04:A2:2B:1A" / "04a22b1a" -> "04A22B1A"; 4-10 byte tag ids.
CREATE FUNCTION internal.normalize_card_uid(p_uid text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := upper(regexp_replace(coalesce(p_uid, ''), '[\s:-]', '', 'g'));
BEGIN
  IF v !~ '^[0-9A-F]{8,20}$' THEN
    PERFORM internal.fail('invalid_input', 'card_uid');
  END IF;
  RETURN v;
END $$;

CREATE FUNCTION internal.card_hash(p_family_id uuid, p_uid text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, public AS $$
  SELECT encode(digest(p_family_id::text || ':' || p_uid, 'sha256'), 'hex')
$$;

-- QR pay codes ---------------------------------------------------------------------

-- A kid shows this at the register: 60 seconds, once. A new code voids the old.
CREATE FUNCTION api.create_pay_code(p_family_id uuid, p_pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_err jsonb;
  v_code text;
  v_id uuid;
  v_expires timestamptz := now() + interval '60 seconds';
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('not_kid');
  END IF;
  IF me.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  UPDATE pay_codes SET voided_at = now() WHERE kid_id = me.id AND used_at IS NULL AND voided_at IS NULL;
  v_code := translate(encode(gen_random_bytes(18), 'base64'), '+/', '-_');
  INSERT INTO pay_codes (family_id, kid_id, code_hash, expires_at)
  VALUES (p_family_id, me.id, encode(digest(v_code, 'sha256'), 'hex'), v_expires)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('ok', true, 'pay_code_id', v_id, 'code', v_code, 'expires_at', v_expires);
END $$;

-- The kid's pay-code screen polls this on realtime events.
CREATE FUNCTION api.pay_code(p_family_id uuid, p_pay_code_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  c pay_codes;
BEGIN
  SELECT * INTO c FROM pay_codes WHERE id = p_pay_code_id AND family_id = p_family_id AND kid_id = me.id;
  IF NOT FOUND THEN
    PERFORM internal.fail('code_invalid');
  END IF;
  RETURN jsonb_build_object('ok', true,
    'status', CASE WHEN c.used_at IS NOT NULL THEN 'used' WHEN c.voided_at IS NOT NULL THEN 'voided'
                   WHEN c.expires_at <= now() THEN 'expired' ELSE 'active' END,
    'sale', CASE WHEN c.sale_id IS NOT NULL THEN internal.sale_json(c.sale_id) END);
END $$;

-- The register scanned a kid's code.
CREATE FUNCTION api.register_charge_code(
  p_family_id uuid, p_code text, p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint,
  p_note text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_code text := regexp_replace(btrim(coalesce(p_code, '')), '^kinomy://pay\?code=', '');
  v_hash text;
  v_prev jsonb;
  v_cart jsonb;
  c pay_codes;
  v_sale uuid;
BEGIN
  IF v_code !~ '^[A-Za-z0-9_-]{16,64}$' THEN
    PERFORM internal.fail('code_invalid');
  END IF;
  v_hash := encode(digest(v_code, 'sha256'), 'hex');
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key, internal.fingerprint('register_charge_code',
    p_family_id::text, v_hash, internal.cart_fingerprint(p_item_ids, p_quantities, p_amount_cents, p_note)));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  v_cart := internal.register_lines(p_family_id, p_item_ids, p_quantities, p_amount_cents, p_note);
  -- Single use: concurrent scans queue on the row, and only the first finds it unused.
  UPDATE pay_codes SET used_at = now()
  WHERE code_hash = v_hash AND family_id = p_family_id
    AND used_at IS NULL AND voided_at IS NULL AND expires_at > now()
  RETURNING * INTO c;
  IF NOT FOUND THEN
    IF EXISTS (SELECT 1 FROM pay_codes WHERE code_hash = v_hash AND family_id = p_family_id AND used_at IS NOT NULL) THEN
      PERFORM internal.fail('code_used');
    END IF;
    PERFORM internal.fail('code_invalid');
  END IF;

  v_sale := internal.new_register_sale(me, c.kid_id, v_cart, p_note, 'qr', 'handed_over');
  PERFORM internal.complete_sale(v_sale, 'qr', 'handed_over');
  UPDATE pay_codes SET sale_id = v_sale WHERE id = c.id;
  PERFORM internal.notify_register_receipt(v_sale);

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(v_sale)));
END $$;

-- NFC cards ---------------------------------------------------------------------------

CREATE FUNCTION api.add_store_card(p_family_id uuid, p_kid_id uuid, p_card_uid text, p_per_tap_cap_cents bigint)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
  v_uid text := internal.normalize_card_uid(p_card_uid);
  v_hash text := internal.card_hash(p_family_id, v_uid);
  v_cap bigint := coalesce(p_per_tap_cap_cents, 500);
  v_id uuid;
BEGIN
  IF v_cap NOT BETWEEN 1 AND 100000 THEN
    PERFORM internal.fail('invalid_amount', 'Card limits are $0.01 to $1,000.');
  END IF;
  IF EXISTS (SELECT 1 FROM store_cards WHERE family_id = p_family_id AND uid_hash = v_hash AND removed_at IS NULL) THEN
    PERFORM internal.fail('card_in_use');
  END IF;
  INSERT INTO store_cards (family_id, kid_id, uid_hash, uid_last4, per_tap_cap_cents, created_by)
  VALUES (p_family_id, kid.id, v_hash, right(v_uid, 4), v_cap, me.id)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('ok', true, 'card_id', v_id);
END $$;

-- NULL arguments leave that setting unchanged.
CREATE FUNCTION api.update_store_card(p_family_id uuid, p_card_id uuid, p_per_tap_cap_cents bigint, p_frozen boolean)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  IF p_per_tap_cap_cents IS NOT NULL AND p_per_tap_cap_cents NOT BETWEEN 1 AND 100000 THEN
    PERFORM internal.fail('invalid_amount', 'Card limits are $0.01 to $1,000.');
  END IF;
  UPDATE store_cards SET per_tap_cap_cents = coalesce(p_per_tap_cap_cents, per_tap_cap_cents),
                         frozen = coalesce(p_frozen, frozen)
  WHERE id = p_card_id AND family_id = p_family_id AND removed_at IS NULL;
  IF NOT FOUND THEN
    PERFORM internal.fail('card_not_found');
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE FUNCTION api.remove_store_card(p_family_id uuid, p_card_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  UPDATE store_cards SET removed_at = now()
  WHERE id = p_card_id AND family_id = p_family_id AND removed_at IS NULL;
  IF NOT FOUND THEN
    PERFORM internal.fail('card_not_found');
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

-- A card tapped on the register: no PIN, capped per tap.
CREATE FUNCTION api.register_charge_card(
  p_family_id uuid, p_card_uid text, p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint,
  p_note text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_hash text := internal.card_hash(p_family_id, internal.normalize_card_uid(p_card_uid));
  v_prev jsonb;
  v_cart jsonb;
  c store_cards;
  v_sale uuid;
BEGIN
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key, internal.fingerprint('register_charge_card',
    p_family_id::text, v_hash, internal.cart_fingerprint(p_item_ids, p_quantities, p_amount_cents, p_note)));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  SELECT sc.* INTO c FROM store_cards sc JOIN memberships m ON m.id = sc.kid_id
  WHERE sc.family_id = p_family_id AND sc.uid_hash = v_hash AND sc.removed_at IS NULL AND m.status = 'active';
  IF NOT FOUND THEN
    PERFORM internal.fail('card_not_found');
  END IF;
  IF c.frozen THEN
    PERFORM internal.fail('card_frozen');
  END IF;
  v_cart := internal.register_lines(p_family_id, p_item_ids, p_quantities, p_amount_cents, p_note);
  IF (v_cart ->> 'total_cents')::bigint > c.per_tap_cap_cents THEN
    PERFORM internal.fail('over_card_limit', format('This card''s limit is %s a tap.', internal.fmt_cents(c.per_tap_cap_cents)));
  END IF;

  v_sale := internal.new_register_sale(me, c.kid_id, v_cart, p_note, 'nfc', 'handed_over', NULL, c.id);
  PERFORM internal.complete_sale(v_sale, 'nfc', 'handed_over');
  PERFORM internal.notify_register_receipt(v_sale);

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(v_sale)));
END $$;

-- Store requests -------------------------------------------------------------------------

-- "Pay $4.00 at the store?" on the kid's phone. Stock is taken only when paid.
CREATE FUNCTION api.register_request(
  p_family_id uuid, p_kid_id uuid, p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint,
  p_note text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
  v_prev jsonb;
  v_cart jsonb;
  v_sale uuid;
BEGIN
  IF kid.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key, internal.fingerprint('register_request',
    p_family_id::text, kid.id::text, internal.cart_fingerprint(p_item_ids, p_quantities, p_amount_cents, p_note)));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  v_cart := internal.register_lines(p_family_id, p_item_ids, p_quantities, p_amount_cents, p_note);
  v_sale := internal.new_register_sale(me, kid.id, v_cart, p_note, 'request', 'awaiting_payment',
    now() + interval '5 minutes');
  PERFORM internal.notify(p_family_id, kid.id, 'store_request', 'Pay at the store?',
    format('%s asks you to pay %s for %s', me.display_name,
      internal.fmt_cents((v_cart ->> 'total_cents')::bigint), internal.sale_memo(v_sale)),
    jsonb_build_object('sale_id', v_sale));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(v_sale)));
END $$;

CREATE FUNCTION api.respond_store_request(
  p_family_id uuid, p_sale_id uuid, p_accept boolean, p_pin text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  s store_sales;
  v_err jsonb;
  v_prev jsonb;
BEGIN
  IF p_accept IS NULL THEN
    PERFORM internal.fail('invalid_input', 'accept');
  END IF;
  IF p_accept THEN
    v_err := internal.verify_pin(me.id, p_pin);
    IF v_err IS NOT NULL THEN
      RETURN v_err;
    END IF;
    v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
      internal.fingerprint('respond_store_request', p_family_id::text, p_sale_id::text));
    IF v_prev IS NOT NULL THEN
      RETURN v_prev;
    END IF;
  END IF;

  s := internal.get_sale(p_family_id, p_sale_id, me, true);
  IF s.kid_id <> me.id OR s.channel <> 'register' THEN
    PERFORM internal.fail('sale_not_found');
  END IF;
  IF s.status <> 'awaiting_payment' THEN
    PERFORM internal.fail('request_closed');
  END IF;
  IF s.expires_at <= now() THEN
    -- Returned, not raised, so the expiry sticks.
    UPDATE store_sales SET status = 'expired', resolved_at = now() WHERE id = s.id;
    v_err := jsonb_build_object('ok', false, 'error', 'request_expired');
    RETURN CASE WHEN p_accept THEN internal.idem_finish(me.id::text, p_idempotency_key, v_err) ELSE v_err END;
  END IF;

  IF NOT p_accept THEN
    UPDATE store_sales SET status = 'declined', resolved_at = now() WHERE id = s.id;
    RETURN jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id));
  END IF;

  PERFORM internal.complete_sale(s.id, 'request', 'handed_over');
  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id)));
END $$;

CREATE FUNCTION api.cancel_store_request(p_family_id uuid, p_sale_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  s store_sales := internal.get_sale(p_family_id, p_sale_id, me, true);
BEGIN
  IF s.status <> 'awaiting_payment' THEN
    PERFORM internal.fail('request_closed');
  END IF;
  UPDATE store_sales SET status = 'canceled', resolved_at = now() WHERE id = s.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Checks the caller's PIN without doing anything (leaving the register).
CREATE FUNCTION api.verify_pin(p_family_id uuid, p_pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  RETURN coalesce(internal.verify_pin(me.id, p_pin), jsonb_build_object('ok', true));
END $$;

-- Jobs ------------------------------------------------------------------------------------

CREATE FUNCTION internal.expire_store_requests(p_now timestamptz) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_n integer;
BEGIN
  UPDATE store_sales SET status = 'expired', resolved_at = p_now
  WHERE status = 'awaiting_payment' AND expires_at <= p_now;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $$;

-- Same as 0012, plus store request expiry and old pay codes.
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
    'store_requests_expired', internal.expire_store_requests(p_now));
  DELETE FROM idempotency_keys WHERE created_at < p_now - interval '30 days';
  DELETE FROM invites WHERE redeemed_at IS NULL AND expires_at < p_now - interval '1 day';
  DELETE FROM kid_login_codes WHERE expires_at < p_now - interval '1 day';
  DELETE FROM pay_codes WHERE sale_id IS NULL AND expires_at < p_now - interval '1 day';
  UPDATE web_login_requests SET status = 'expired' WHERE status IN ('pending', 'approved') AND expires_at < p_now;
  RETURN r;
END $$;

-- Home --------------------------------------------------------------------------------------
-- Same as 0009, plus to_hand_over_count (parents) and store_requests (kids).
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
      ELSE '[]'::jsonb END);
END $$;

GRANT EXECUTE ON FUNCTION
  api.create_pay_code(uuid, text),
  api.pay_code(uuid, uuid),
  api.register_charge_code(uuid, text, uuid[], integer[], bigint, text, text),
  api.add_store_card(uuid, uuid, text, bigint),
  api.update_store_card(uuid, uuid, bigint, boolean),
  api.remove_store_card(uuid, uuid),
  api.register_charge_card(uuid, text, uuid[], integer[], bigint, text, text),
  api.register_request(uuid, uuid, uuid[], integer[], bigint, text, text),
  api.respond_store_request(uuid, uuid, boolean, text, text),
  api.cancel_store_request(uuid, uuid),
  api.verify_pin(uuid, text) TO kinomy_user;
