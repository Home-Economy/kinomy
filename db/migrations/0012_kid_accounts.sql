-- Parent-created kid accounts and QR sign-in.
--
-- A parent adds a kid on their own phone. The API server makes a Clerk login
-- for the kid with no email and no password, then calls service.create_kid.
-- The kid signs in by scanning a one-time code from the parent's phone; the
-- server trades it (service.redeem_kid_login_code) for a short-lived Clerk
-- sign-in token. Kids who made their own account still join with an invite,
-- and a signed-in kid joins a second family the same way.

CREATE TABLE public.kid_login_codes (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id     uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  membership_id uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  code_hash     bytea NOT NULL UNIQUE,          -- sha256 of the code; the code itself is never stored
  created_by    uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  created_at    timestamptz NOT NULL DEFAULT now(),
  expires_at    timestamptz NOT NULL,
  used_at       timestamptz
);
CREATE INDEX kid_login_codes_membership_idx ON public.kid_login_codes (membership_id);
-- No grants and no policies: only the functions below touch it.
ALTER TABLE public.kid_login_codes ENABLE ROW LEVEL SECURITY;

-- A login that is a parent in any family must never get a kid sign-in code:
-- the code would hand out a session with parent powers elsewhere.
CREATE FUNCTION internal.login_is_parent_anywhere(p_user_id text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT EXISTS (SELECT 1 FROM memberships WHERE user_id = p_user_id AND role = 'parent' AND status = 'active')
$$;

-- Issues a 10-minute, single-use code for a kid. Any older unused code for
-- the same kid stops working.
CREATE FUNCTION internal.issue_kid_login_code(p_kid public.memberships, p_by public.memberships) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_code text := rtrim(translate(encode(gen_random_bytes(24), 'base64'), '+/', '-_'), '=');
  v_expires timestamptz := now() + interval '10 minutes';
BEGIN
  DELETE FROM kid_login_codes WHERE membership_id = p_kid.id AND used_at IS NULL;
  INSERT INTO kid_login_codes (family_id, membership_id, code_hash, created_by, expires_at)
  VALUES (p_kid.family_id, p_kid.id, digest(v_code, 'sha256'), p_by.id, v_expires);
  RETURN jsonb_build_object('code', v_code, 'expires_at', v_expires);
END $$;

-- Before the server creates a Clerk login: is the caller a parent here, and
-- is the handle usable? (service.create_kid checks again; this just avoids
-- making logins that would be thrown away.)
CREATE FUNCTION api.check_new_kid(p_family_id uuid, p_handle text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_handle text := internal.normalize_handle(p_handle);
BEGIN
  IF EXISTS (SELECT 1 FROM memberships WHERE family_id = p_family_id AND handle = v_handle) THEN
    PERFORM internal.fail('handle_taken');
  END IF;
  RETURN jsonb_build_object('ok', true, 'handle', v_handle);
END $$;

-- Trusted server code, after Clerk created p_kid_user_id for this kid.
-- p_parent_user_id is the signed-in parent who asked.
CREATE FUNCTION service.create_kid(
  p_parent_user_id text, p_family_id uuid, p_kid_user_id text, p_display_name text, p_handle text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  parent memberships;
  kid memberships;
  v_parent uuid;
BEGIN
  SELECT * INTO parent FROM memberships
  WHERE family_id = p_family_id AND user_id = p_parent_user_id AND status = 'active';
  IF NOT FOUND THEN
    PERFORM internal.fail('not_a_member');
  END IF;
  IF parent.role <> 'parent' THEN
    PERFORM internal.fail('parent_only');
  END IF;

  INSERT INTO users (id, display_name)
  VALUES (p_kid_user_id, internal.clean_name(p_display_name, 40))
  ON CONFLICT (id) DO NOTHING;

  kid := internal.add_member(p_family_id, p_kid_user_id, 'kid', p_display_name, p_handle);

  FOR v_parent IN
    SELECT id FROM memberships
    WHERE family_id = p_family_id AND role = 'parent' AND status = 'active' AND id <> parent.id
  LOOP
    PERFORM internal.notify(p_family_id, v_parent, 'member_joined', 'New family member',
      format('%s added %s ($%s) to the family.', parent.display_name, kid.display_name, kid.handle),
      jsonb_build_object('membership_id', kid.id));
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'family_id', p_family_id, 'membership_id', kid.id)
    || internal.issue_kid_login_code(kid, parent);
END $$;

-- A parent makes a fresh sign-in code for one of their kids (new phone,
-- signed out, ...).
CREATE FUNCTION api.create_kid_login_code(p_family_id uuid, p_kid_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
BEGIN
  IF internal.login_is_parent_anywhere(kid.user_id) THEN
    PERFORM internal.fail('not_allowed');
  END IF;
  RETURN jsonb_build_object('ok', true, 'membership_id', kid.id) || internal.issue_kid_login_code(kid, me);
END $$;

-- Trusted server code: trade a scanned code for the kid's login id. The
-- server then asks Clerk for a sign-in token for that login.
CREATE FUNCTION service.redeem_kid_login_code(p_code text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  c kid_login_codes;
  kid memberships;
BEGIN
  SELECT * INTO c FROM kid_login_codes WHERE code_hash = digest(coalesce(p_code, ''), 'sha256') FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('login_code_invalid');
  END IF;
  IF c.used_at IS NOT NULL THEN
    PERFORM internal.fail('login_code_used');
  END IF;
  IF c.expires_at <= now() THEN
    PERFORM internal.fail('login_code_expired');
  END IF;

  SELECT * INTO kid FROM memberships WHERE id = c.membership_id;
  IF kid.status <> 'active' OR kid.role <> 'kid' OR kid.user_id IS NULL THEN
    PERFORM internal.fail('login_code_invalid');
  END IF;
  IF internal.login_is_parent_anywhere(kid.user_id) THEN
    PERFORM internal.fail('not_allowed');
  END IF;

  UPDATE kid_login_codes SET used_at = now() WHERE id = c.id;
  RETURN jsonb_build_object('ok', true, 'user_id', kid.user_id, 'family_id', kid.family_id, 'membership_id', kid.id);
END $$;

-- Removing a kid drops their codes too (remove_kid keeps the membership row,
-- anonymized; the redeem check above already refuses it).
CREATE OR REPLACE FUNCTION internal.run_jobs(p_now timestamptz DEFAULT now()) RETURNS jsonb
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
  DELETE FROM kid_login_codes WHERE expires_at < p_now - interval '1 day';
  UPDATE web_login_requests SET status = 'expired' WHERE status IN ('pending', 'approved') AND expires_at < p_now;
  RETURN r;
END $$;

GRANT EXECUTE ON FUNCTION
  api.check_new_kid(uuid, text),
  api.create_kid_login_code(uuid, uuid) TO kinomy_user;
GRANT EXECUTE ON FUNCTION
  service.create_kid(text, uuid, text, text, text),
  service.redeem_kid_login_code(text) TO kinomy_service;
