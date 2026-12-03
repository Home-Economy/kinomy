-- 0007 Activity feed, removing a kid, login lookups for parents, service
-- functions (Clerk webhook, push worker), and the job runner.

-- Activity -------------------------------------------------------------------------------

CREATE FUNCTION internal.member_card(p_membership_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object('membership_id', id, 'display_name', display_name, 'handle', handle, 'role', role)
  FROM memberships WHERE id = p_membership_id
$$;

-- The feed, newest first. Kids see transactions touching their accounts;
-- parents see the whole family. direction is from the viewer's side: kids by
-- their Cash + Savings, parents by the treasury.
--   in / out   money came to / left the viewer
--   internal   moved between the viewer's own accounts (Cash <-> Savings)
--   other      between other people (a parent viewing a sibling payment)
-- Page with p_before_seq = the last item's seq.
CREATE FUNCTION api.activity(p_family_id uuid, p_before_seq bigint DEFAULT NULL, p_limit integer DEFAULT 30) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_mine uuid[];
  v_treasury uuid := internal.treasury_id(p_family_id);
BEGIN
  v_mine := CASE WHEN me.role = 'parent' THEN ARRAY[v_treasury]
                 ELSE ARRAY(SELECT id FROM accounts WHERE membership_id = me.id) END;

  RETURN jsonb_build_object('ok', true, 'items', coalesce((
    SELECT jsonb_agg(item ORDER BY seq DESC) FROM (
      SELECT t.seq, jsonb_build_object(
        'transaction_id', t.id,
        'seq', t.seq,
        'kind', t.kind,
        'created_at', t.created_at,
        'memo', t.memo,
        'amount_cents', amt.gross,
        'direction', CASE WHEN amt.mine > 0 THEN 'in' WHEN amt.mine < 0 THEN 'out'
                          WHEN amt.touches_mine THEN 'internal' ELSE 'other' END,
        'from', internal.member_card(coalesce(
           (SELECT a.membership_id FROM entries e JOIN accounts a ON a.id = e.account_id
            WHERE e.transaction_id = t.id AND e.amount_cents < 0 AND a.membership_id IS NOT NULL LIMIT 1),
           CASE WHEN amt.treasury < 0 THEN
             (SELECT id FROM memberships WHERE id = t.initiated_by AND role = 'parent') END)),
        'to', internal.member_card(coalesce(
           (SELECT a.membership_id FROM entries e JOIN accounts a ON a.id = e.account_id
            WHERE e.transaction_id = t.id AND e.amount_cents > 0 AND a.membership_id IS NOT NULL LIMIT 1),
           CASE WHEN amt.treasury > 0 THEN coalesce(
             (t.metadata ->> 'to_membership_id')::uuid,
             (SELECT id FROM memberships WHERE id = t.initiated_by AND role = 'parent')) END))
      ) AS item
      FROM transactions t
      CROSS JOIN LATERAL (
        SELECT sum(e.amount_cents) FILTER (WHERE e.account_id = ANY (v_mine)) AS mine,
               bool_or(e.account_id = ANY (v_mine)) AS touches_mine,
               sum(e.amount_cents) FILTER (WHERE e.amount_cents > 0) AS gross,
               sum(e.amount_cents) FILTER (WHERE e.account_id = v_treasury) AS treasury
        FROM entries e WHERE e.transaction_id = t.id) amt
      WHERE t.family_id = p_family_id
        AND (p_before_seq IS NULL OR t.seq < p_before_seq)
        AND (me.role = 'parent' OR amt.touches_mine)
      ORDER BY t.seq DESC
      LIMIT least(greatest(coalesce(p_limit, 30), 1), 100)
    ) x), '[]'::jsonb));
END $$;

-- Removing a kid --------------------------------------------------------------------------
-- Balances go back to the treasury, personal data is deleted, and the ledger
-- keeps its rows attached to an anonymized "Removed member".

CREATE FUNCTION internal.remove_kid(p_kid public.memberships, p_by uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_accounts uuid[];
  v_amounts bigint[];
  v_total bigint;
  v_photos text[];
  v_last boolean;
BEGIN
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
  UPDATE memberships SET
    status = 'removed', user_id = NULL, removed_at = now(), frozen = false, daily_send_limit_cents = NULL,
    display_name = 'Removed member', handle = 'removed_' || substr(md5(id::text), 1, 12)
  WHERE id = p_kid.id;

  -- If this was their only family, the login goes too.
  v_last := NOT EXISTS (SELECT 1 FROM memberships WHERE user_id = p_kid.user_id AND status = 'active');
  IF v_last THEN
    DELETE FROM users WHERE id = p_kid.user_id;
  END IF;

  RETURN jsonb_build_object('ok', true, 'user_id', p_kid.user_id, 'delete_login', v_last,
                            'photo_paths', to_jsonb(coalesce(v_photos, '{}')));
END $$;

-- A parent removes a kid and deletes their data. The API then deletes the
-- photos and, if delete_login, the Clerk user.
CREATE FUNCTION api.remove_member(p_family_id uuid, p_kid_id uuid, p_pin text, p_idempotency_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
  v_err jsonb;
  v_prev jsonb;
BEGIN
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('remove_member', p_family_id::text, kid.id::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;
  RETURN internal.idem_finish(me.id::text, p_idempotency_key, internal.remove_kid(kid, me.id));
END $$;

-- The Clerk user id of a kid, for a parent's password reset or "sign out
-- everywhere" (done by the API with Clerk's Backend API). Refused if that
-- login is a parent anywhere: adults' accounts are not resettable by others.
CREATE FUNCTION api.kid_login_id(p_family_id uuid, p_kid_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
BEGIN
  IF EXISTS (SELECT 1 FROM memberships WHERE user_id = kid.user_id AND role = 'parent' AND status = 'active') THEN
    PERFORM internal.fail('not_allowed');
  END IF;
  RETURN jsonb_build_object('ok', true, 'user_id', kid.user_id);
END $$;

GRANT EXECUTE ON FUNCTION
  api.activity(uuid, bigint, integer),
  api.remove_member(uuid, uuid, text, text),
  api.kid_login_id(uuid, uuid) TO kinomy_user;

-- Service functions (trusted server code only) ------------------------------------------

-- Clerk webhook: user.created / user.updated.
CREATE FUNCTION service.upsert_user(p_user_id text, p_display_name text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  INSERT INTO users (id, display_name) VALUES (p_user_id, left(p_display_name, 60))
  ON CONFLICT (id) DO UPDATE SET display_name = excluded.display_name, updated_at = now()
$$;

-- Clerk webhook: user.deleted. Kid memberships are removed as above; parent
-- memberships are anonymized (parents hold no balances).
CREATE FUNCTION service.delete_user(p_user_id text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE m memberships;
BEGIN
  FOR m IN SELECT * FROM memberships WHERE user_id = p_user_id AND status = 'active' AND role = 'kid' LOOP
    PERFORM internal.remove_kid(m, NULL);
  END LOOP;
  UPDATE memberships SET
    status = 'removed', user_id = NULL, removed_at = now(),
    display_name = 'Removed member', handle = 'removed_' || substr(md5(id::text), 1, 12)
  WHERE user_id = p_user_id;
  DELETE FROM member_pins p USING memberships mm WHERE mm.id = p.membership_id AND mm.status = 'removed';
  DELETE FROM users WHERE id = p_user_id;
END $$;

-- Push worker: claims up to p_limit undelivered notifications (marking them
-- pushed, so each is attempted once) with the recipient's device tokens.
CREATE FUNCTION service.claim_pushes(p_limit integer DEFAULT 100)
RETURNS TABLE (notification_id uuid, kind text, title text, body text, data jsonb,
               platform public.device_platform, push_token text)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  WITH claimed AS (
    UPDATE notifications SET pushed_at = now()
    WHERE id IN (SELECT id FROM notifications WHERE pushed_at IS NULL ORDER BY created_at
                 LIMIT p_limit FOR UPDATE SKIP LOCKED)
    RETURNING id, recipient_id, kind, title, body, data)
  SELECT c.id, c.kind, c.title, c.body, c.data, d.platform, d.push_token
  FROM claimed c
  JOIN memberships m ON m.id = c.recipient_id AND m.status = 'active'
  JOIN devices d ON d.user_id = m.user_id
$$;

-- Push worker: a token the platform says is dead.
CREATE FUNCTION service.drop_device(p_push_token text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  DELETE FROM devices WHERE push_token = p_push_token
$$;

-- The caller's family ids, for the realtime socket to filter events.
CREATE FUNCTION service.membership_ids_for(p_user_id text)
RETURNS TABLE (membership_id uuid, family_id uuid, role public.member_role)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT id, family_id, role FROM memberships WHERE user_id = p_user_id AND status = 'active'
$$;

GRANT EXECUTE ON FUNCTION
  service.upsert_user(text, text),
  service.delete_user(text),
  service.claim_pushes(integer),
  service.drop_device(text),
  service.membership_ids_for(text) TO kinomy_service;

-- Jobs ----------------------------------------------------------------------------------

-- Everything scheduled. Every step is idempotent, so running it often (or
-- twice) is harmless. pg_cron calls this every 15 minutes (0008).
CREATE FUNCTION internal.run_jobs(p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r jsonb;
BEGIN
  r := jsonb_build_object(
    'chores_created', internal.generate_chore_occurrences(p_now),
    'chores_expired', internal.expire_chores(p_now),
    'allowances_paid', internal.run_allowances(p_now),
    'interest_days', internal.accrue_interest(p_now),
    'interest_months', internal.pay_interest(p_now));
  DELETE FROM idempotency_keys WHERE created_at < p_now - interval '30 days';
  DELETE FROM invites WHERE redeemed_at IS NULL AND expires_at < p_now - interval '1 day';
  UPDATE web_login_requests SET status = 'expired' WHERE status IN ('pending', 'approved') AND expires_at < p_now;
  RETURN r;
END $$;
