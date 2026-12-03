-- 0004 Payments: pay, charge, money requests, Cash <-> Savings.
--
-- Pattern for every money action:
--   1. who is calling, in which family (require_member / require_parent)
--   2. validate inputs
--   3. PIN (if needed). A wrong PIN is RETURNED, not raised, so the failed
--      attempt is committed.
--   4. idempotency (replay the first result for a repeated key)
--   5. lock accounts, check rules (frozen, daily limit), post, notify
--   6. store and return the result

CREATE TYPE public.request_status AS ENUM ('pending', 'paid', 'declined', 'canceled');

CREATE TABLE public.money_requests (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id      uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  requester_id   uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  payer_id       uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  amount_cents   bigint NOT NULL CHECK (amount_cents > 0),
  memo           text CHECK (char_length(memo) <= 140),
  status         public.request_status NOT NULL DEFAULT 'pending',
  created_at     timestamptz NOT NULL DEFAULT now(),
  resolved_at    timestamptz,
  transaction_id uuid REFERENCES public.transactions (id),
  CHECK (requester_id <> payer_id)
);
CREATE INDEX money_requests_payer_idx ON public.money_requests (payer_id, status);
CREATE INDEX money_requests_requester_idx ON public.money_requests (requester_id, status);

ALTER TABLE public.money_requests ENABLE ROW LEVEL SECURITY;
CREATE POLICY money_requests_visible ON public.money_requests FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id)
         OR requester_id IN (SELECT internal.my_membership_ids())
         OR payer_id IN (SELECT internal.my_membership_ids()));
GRANT SELECT ON public.money_requests TO kinomy_user;

-- Helpers -----------------------------------------------------------------------

-- Amounts are positive integer cents, at most $1,000,000.
CREATE FUNCTION internal.require_amount(p_cents bigint) RETURNS bigint
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF p_cents IS NULL OR p_cents <= 0 OR p_cents > 100000000 THEN
    PERFORM internal.fail('invalid_amount');
  END IF;
  RETURN p_cents;
END $$;

CREATE FUNCTION internal.clean_memo(p_memo text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := nullif(btrim(p_memo), '');
BEGIN
  IF char_length(v) > 140 THEN
    PERFORM internal.fail('memo_too_long');
  END IF;
  RETURN v;
END $$;

CREATE FUNCTION internal.fmt_cents(p_cents bigint) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_cents < 0 THEN '-' ELSE '' END || '$' || to_char(abs(p_cents) / 100.0, 'FM999,999,999,990.00')
$$;

CREATE FUNCTION internal.with_memo(p_text text, p_memo text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT p_text || coalesce(': ' || p_memo, '')
$$;

-- Fingerprint of a request's parameters, so a reused key with different
-- parameters is refused instead of replayed.
CREATE FUNCTION internal.fingerprint(VARIADIC p_parts text[]) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT md5(array_to_json(p_parts)::text)
$$;

-- Start of "today" in the family's time zone.
CREATE FUNCTION internal.family_day_start(p_family_id uuid) RETURNS timestamptz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT date_trunc('day', now() AT TIME ZONE f.timezone) AT TIME ZONE f.timezone
  FROM families f WHERE f.id = p_family_id
$$;

-- How much a kid has sent to family members today (payments and accepted
-- requests; not Savings moves).
CREATE FUNCTION internal.sent_today_cents(p_member public.memberships) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(-sum(e.amount_cents), 0)::bigint
  FROM entries e JOIN transactions t ON t.id = e.transaction_id
  WHERE e.account_id = internal.account_id(p_member.id, 'cash')
    AND e.amount_cents < 0
    AND t.kind IN ('payment', 'request_payment')
    AND e.created_at >= internal.family_day_start(p_member.family_id)
$$;

-- Rules for a kid sending money to someone. Call with the kid's Cash locked
-- so concurrent sends are counted one after another.
CREATE FUNCTION internal.check_kid_can_send(p_member_id uuid, p_amount bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE m memberships;
BEGIN
  SELECT * INTO m FROM memberships WHERE id = p_member_id;
  IF m.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;
  IF m.daily_send_limit_cents IS NOT NULL
     AND internal.sent_today_cents(m) + p_amount > m.daily_send_limit_cents THEN
    PERFORM internal.fail('daily_limit_exceeded',
      format('%s left today', internal.fmt_cents(greatest(m.daily_send_limit_cents - internal.sent_today_cents(m), 0))));
  END IF;
END $$;

-- Moves money from one member's wallet to another's (a kid's Cash, or the
-- treasury for a parent), enforcing kid sending rules.
CREATE FUNCTION internal.transfer_between_members(
  p_from public.memberships, p_to public.memberships, p_amount bigint, p_memo text, p_kind public.txn_kind
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_from uuid := internal.wallet_id(p_from);
  v_to uuid := internal.wallet_id(p_to);
BEGIN
  IF p_from.role = 'parent' AND p_to.role = 'parent' THEN
    PERFORM internal.fail('invalid_recipient');
  END IF;
  PERFORM internal.lock_accounts(ARRAY[v_from, v_to]);
  IF p_from.role = 'kid' THEN
    PERFORM internal.check_kid_can_send(p_from.id, p_amount);
  END IF;
  -- to_membership_id: a parent recipient's money lands in the shared
  -- treasury, so the feed needs this to say which parent was paid.
  RETURN internal.post_transaction(p_from.family_id, p_kind, p_from.id, p_memo,
    ARRAY[v_from, v_to], ARRAY[-p_amount, p_amount], jsonb_build_object('to_membership_id', p_to.id));
END $$;

-- Pay ---------------------------------------------------------------------------------

-- Pay a family member. Parents pay from the treasury; kids from Cash.
CREATE FUNCTION api.pay(
  p_family_id uuid, p_to_membership_id uuid, p_amount_cents bigint, p_memo text, p_pin text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  recipient memberships := internal.get_member(p_family_id, p_to_membership_id);
  v_amount bigint := internal.require_amount(p_amount_cents);
  v_memo text := internal.clean_memo(p_memo);
  v_err jsonb;
  v_prev jsonb;
  v_txn uuid;
BEGIN
  IF recipient.id = me.id THEN
    PERFORM internal.fail('cannot_pay_self');
  END IF;
  IF me.role = 'parent' AND recipient.role = 'parent' THEN
    PERFORM internal.fail('invalid_recipient');
  END IF;
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('pay', p_family_id::text, recipient.id::text, v_amount::text, v_memo));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  v_txn := internal.transfer_between_members(me, recipient, v_amount, v_memo,
    CASE WHEN me.role = 'parent' THEN 'parent_send' ELSE 'payment' END::txn_kind);

  PERFORM internal.notify(p_family_id, recipient.id, 'payment_received', 'You got paid',
    internal.with_memo(format('%s paid you %s', me.display_name, internal.fmt_cents(v_amount)), v_memo),
    jsonb_build_object('transaction_id', v_txn, 'amount_cents', v_amount));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'transaction_id', v_txn, 'amount_cents', v_amount));
END $$;

-- A parent takes money from a kid back to the treasury (a fine, a refund).
CREATE FUNCTION api.charge(
  p_family_id uuid, p_kid_membership_id uuid, p_amount_cents bigint, p_memo text, p_pin text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_membership_id);
  v_amount bigint := internal.require_amount(p_amount_cents);
  v_memo text := internal.clean_memo(p_memo);
  v_err jsonb;
  v_prev jsonb;
  v_txn uuid;
BEGIN
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('charge', p_family_id::text, kid.id::text, v_amount::text, v_memo));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  v_txn := internal.post_transaction(p_family_id, 'parent_charge', me.id, v_memo,
    ARRAY[internal.account_id(kid.id, 'cash'), internal.treasury_id(p_family_id)], ARRAY[-v_amount, v_amount]);

  PERFORM internal.notify(p_family_id, kid.id, 'charged', 'Money taken',
    internal.with_memo(format('%s charged you %s', me.display_name, internal.fmt_cents(v_amount)), v_memo),
    jsonb_build_object('transaction_id', v_txn, 'amount_cents', v_amount));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'transaction_id', v_txn, 'amount_cents', v_amount));
END $$;

-- Requests -----------------------------------------------------------------------------

-- Ask a family member for money. No PIN: nothing moves until they accept.
CREATE FUNCTION api.request_money(
  p_family_id uuid, p_from_membership_id uuid, p_amount_cents bigint, p_memo text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  payer memberships := internal.get_member(p_family_id, p_from_membership_id);
  v_amount bigint := internal.require_amount(p_amount_cents);
  v_memo text := internal.clean_memo(p_memo);
  v_prev jsonb;
  v_id uuid;
BEGIN
  IF payer.id = me.id THEN
    PERFORM internal.fail('cannot_pay_self');
  END IF;
  IF me.role = 'parent' AND payer.role = 'parent' THEN
    PERFORM internal.fail('invalid_recipient');
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('request', p_family_id::text, payer.id::text, v_amount::text, v_memo));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  INSERT INTO money_requests (family_id, requester_id, payer_id, amount_cents, memo)
  VALUES (p_family_id, me.id, payer.id, v_amount, v_memo)
  RETURNING id INTO v_id;

  PERFORM internal.notify(p_family_id, payer.id, 'money_requested', 'Money requested',
    internal.with_memo(format('%s requested %s', me.display_name, internal.fmt_cents(v_amount)), v_memo),
    jsonb_build_object('request_id', v_id, 'amount_cents', v_amount));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'request_id', v_id));
END $$;

-- The payer accepts (PIN required; money moves) or declines.
CREATE FUNCTION api.respond_request(
  p_family_id uuid, p_request_id uuid, p_accept boolean, p_pin text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  req money_requests;
  requester memberships;
  v_err jsonb;
  v_prev jsonb;
  v_txn uuid;
BEGIN
  IF p_accept IS NULL THEN
    PERFORM internal.fail('invalid_value');
  END IF;
  IF p_accept THEN
    v_err := internal.verify_pin(me.id, p_pin);
    IF v_err IS NOT NULL THEN
      RETURN v_err;
    END IF;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('respond', p_family_id::text, p_request_id::text, p_accept::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  SELECT * INTO req FROM money_requests WHERE id = p_request_id AND family_id = p_family_id FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('request_not_found');
  END IF;
  IF req.payer_id <> me.id THEN
    PERFORM internal.fail('not_payer');
  END IF;
  IF req.status <> 'pending' THEN
    PERFORM internal.fail('request_not_pending');
  END IF;
  SELECT * INTO requester FROM memberships WHERE id = req.requester_id AND status = 'active';
  IF NOT FOUND THEN
    PERFORM internal.fail('member_not_found');
  END IF;

  IF p_accept THEN
    v_txn := internal.transfer_between_members(me, requester, req.amount_cents, req.memo, 'request_payment');
    UPDATE money_requests SET status = 'paid', resolved_at = now(), transaction_id = v_txn WHERE id = req.id;
    PERFORM internal.notify(p_family_id, requester.id, 'request_paid', 'Request paid',
      internal.with_memo(format('%s paid your request for %s', me.display_name, internal.fmt_cents(req.amount_cents)), req.memo),
      jsonb_build_object('request_id', req.id, 'transaction_id', v_txn, 'amount_cents', req.amount_cents));
  ELSE
    UPDATE money_requests SET status = 'declined', resolved_at = now() WHERE id = req.id;
    PERFORM internal.notify(p_family_id, requester.id, 'request_declined', 'Request declined',
      format('%s declined your request for %s', me.display_name, internal.fmt_cents(req.amount_cents)),
      jsonb_build_object('request_id', req.id));
  END IF;

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'request_id', req.id, 'status', CASE WHEN p_accept THEN 'paid' ELSE 'declined' END,
                       'transaction_id', v_txn));
END $$;

CREATE FUNCTION api.cancel_request(p_family_id uuid, p_request_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  req money_requests;
BEGIN
  SELECT * INTO req FROM money_requests WHERE id = p_request_id AND family_id = p_family_id FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('request_not_found');
  END IF;
  IF req.requester_id <> me.id THEN
    PERFORM internal.fail('not_requester');
  END IF;
  IF req.status <> 'pending' THEN
    PERFORM internal.fail('request_not_pending');
  END IF;
  UPDATE money_requests SET status = 'canceled', resolved_at = now() WHERE id = req.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Savings -------------------------------------------------------------------------------

-- Cash -> Savings. No PIN (money stays with the kid); allowed when frozen.
CREATE FUNCTION api.move_to_savings(p_family_id uuid, p_amount_cents bigint, p_idempotency_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_amount bigint := internal.require_amount(p_amount_cents);
  v_prev jsonb;
  v_txn uuid;
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kids_only');
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('to_savings', p_family_id::text, v_amount::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;
  v_txn := internal.post_transaction(p_family_id, 'savings_deposit', me.id, NULL,
    ARRAY[internal.account_id(me.id, 'cash'), internal.account_id(me.id, 'savings')], ARRAY[-v_amount, v_amount]);
  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'transaction_id', v_txn, 'amount_cents', v_amount));
END $$;

-- Savings -> Cash. Needs the PIN; blocked while frozen.
CREATE FUNCTION api.move_from_savings(p_family_id uuid, p_amount_cents bigint, p_pin text, p_idempotency_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_amount bigint := internal.require_amount(p_amount_cents);
  v_err jsonb;
  v_prev jsonb;
  v_txn uuid;
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kids_only');
  END IF;
  IF me.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('from_savings', p_family_id::text, v_amount::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;
  v_txn := internal.post_transaction(p_family_id, 'savings_withdrawal', me.id, NULL,
    ARRAY[internal.account_id(me.id, 'savings'), internal.account_id(me.id, 'cash')], ARRAY[-v_amount, v_amount]);
  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'transaction_id', v_txn, 'amount_cents', v_amount));
END $$;

GRANT EXECUTE ON FUNCTION api.pay(uuid, uuid, bigint, text, text, text),
  api.charge(uuid, uuid, bigint, text, text, text),
  api.request_money(uuid, uuid, bigint, text, text),
  api.respond_request(uuid, uuid, boolean, text, text),
  api.cancel_request(uuid, uuid),
  api.move_to_savings(uuid, bigint, text),
  api.move_from_savings(uuid, bigint, text, text) TO kinomy_user;
