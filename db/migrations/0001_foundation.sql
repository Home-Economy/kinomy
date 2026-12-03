-- 0001 Foundation: roles, schemas, identity tables, caller helpers,
-- PIN verification, idempotency keys, notifications outbox.
--
-- Schemas:
--   public    tables. Clients (kinomy_user) may only SELECT, filtered by RLS.
--   api       functions clients may call. All money moves happen here.
--   internal  helpers. Only the RLS helpers are executable by clients.
--   service   functions for trusted server code (webhooks, workers).

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Roles (cluster-wide). init.sql creates them for local dev; this keeps
-- migrations self-contained for other environments.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'kinomy_user') THEN
    CREATE ROLE kinomy_user NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'kinomy_service') THEN
    CREATE ROLE kinomy_service NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'kinomy_api') THEN
    CREATE ROLE kinomy_api NOLOGIN NOINHERIT;
  END IF;
END $$;
GRANT kinomy_user, kinomy_service TO kinomy_api;

-- Nothing is executable unless granted explicitly.
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

CREATE SCHEMA internal;
CREATE SCHEMA api;
CREATE SCHEMA service;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO kinomy_user, kinomy_service;
GRANT USAGE ON SCHEMA internal TO kinomy_user, kinomy_service;
GRANT USAGE ON SCHEMA api TO kinomy_user;
GRANT USAGE ON SCHEMA service TO kinomy_service;

-- Types ----------------------------------------------------------------------
CREATE TYPE public.member_role AS ENUM ('parent', 'kid');
CREATE TYPE public.member_status AS ENUM ('active', 'removed');
CREATE TYPE public.invite_kind AS ENUM ('parent', 'kid');
CREATE TYPE public.device_platform AS ENUM ('ios', 'android', 'web');
CREATE TYPE public.web_login_status AS ENUM ('pending', 'approved', 'consumed', 'expired');

-- Tables ---------------------------------------------------------------------

-- A person with a Clerk login. id is the Clerk user id (a string, not a uuid).
-- Kids have no email; we store nothing beyond what the app shows.
CREATE TABLE public.users (
  id           text PRIMARY KEY CHECK (char_length(id) BETWEEN 1 AND 128),
  display_name text CHECK (char_length(display_name) <= 60),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

-- One family = one economy.
CREATE TABLE public.families (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name             text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 40),
  timezone         text NOT NULL DEFAULT 'America/New_York',
  -- Annual savings interest rate in basis points (500 = 5.00%).
  savings_rate_bps integer NOT NULL DEFAULT 0 CHECK (savings_rate_bps BETWEEN 0 AND 10000),
  created_by       text REFERENCES public.users (id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);

-- A user's place in a family. Role, handle, controls and history are all
-- per membership, so a kid in two households has two separate lives.
-- Removed members keep their row (anonymized) so the ledger stays whole.
CREATE TABLE public.memberships (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id              uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  user_id                text REFERENCES public.users (id) ON DELETE RESTRICT,
  role                   public.member_role NOT NULL,
  status                 public.member_status NOT NULL DEFAULT 'active',
  handle                 text NOT NULL CHECK (handle ~ '^[a-z0-9_]{3,20}$'),
  display_name           text NOT NULL CHECK (char_length(btrim(display_name)) BETWEEN 1 AND 40),
  frozen                 boolean NOT NULL DEFAULT false,
  daily_send_limit_cents bigint CHECK (daily_send_limit_cents >= 0),
  created_at             timestamptz NOT NULL DEFAULT now(),
  removed_at             timestamptz,
  CHECK ((status = 'active') = (user_id IS NOT NULL)),
  UNIQUE (family_id, handle)
);
CREATE UNIQUE INDEX memberships_one_active_per_user ON public.memberships (family_id, user_id) WHERE status = 'active';
CREATE INDEX memberships_user_idx ON public.memberships (user_id);

-- 4-digit PIN per membership, bcrypt-hashed. Never readable by clients.
CREATE TABLE public.member_pins (
  membership_id   uuid PRIMARY KEY REFERENCES public.memberships (id) ON DELETE CASCADE,
  pin_hash        text NOT NULL,
  failed_attempts integer NOT NULL DEFAULT 0,
  locked_until    timestamptz,
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- Single-use invites. Only the sha256 of the token is stored.
CREATE TABLE public.invites (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id   uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kind        public.invite_kind NOT NULL,
  token_hash  bytea NOT NULL UNIQUE,
  created_by  uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  expires_at  timestamptz NOT NULL,
  redeemed_at timestamptz,
  redeemed_by uuid REFERENCES public.memberships (id) ON DELETE SET NULL
);
CREATE INDEX invites_family_idx ON public.invites (family_id);

-- Stored results of money requests, keyed by (caller scope, client key), so a
-- retry or double-tap replays the first result instead of acting twice.
CREATE TABLE public.idempotency_keys (
  scope       text NOT NULL,
  key         text NOT NULL,
  fingerprint text NOT NULL,
  result      jsonb,
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (scope, key)
);

-- Push tokens.
CREATE TABLE public.devices (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      text NOT NULL REFERENCES public.users (id) ON DELETE CASCADE,
  platform     public.device_platform NOT NULL,
  push_token   text NOT NULL UNIQUE CHECK (char_length(push_token) <= 4096),
  created_at   timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX devices_user_idx ON public.devices (user_id);

-- Web sign-in by QR (Project 4). The site shows a code; a signed-in phone
-- approves it; the server mints a Clerk sign-in token for the approving user.
CREATE TABLE public.web_login_requests (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code_hash    bytea NOT NULL UNIQUE,
  status       public.web_login_status NOT NULL DEFAULT 'pending',
  approved_by  text REFERENCES public.users (id) ON DELETE CASCADE,
  created_at   timestamptz NOT NULL DEFAULT now(),
  expires_at   timestamptz NOT NULL,
  approved_at  timestamptz,
  consumed_at  timestamptz
);

-- Notifications outbox, written in the same transaction as the event.
-- A worker delivers push; the app reads the list.
CREATE TABLE public.notifications (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id    uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  recipient_id uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  kind         text NOT NULL,
  title        text NOT NULL,
  body         text NOT NULL,
  data         jsonb NOT NULL DEFAULT '{}',
  created_at   timestamptz NOT NULL DEFAULT now(),
  read_at      timestamptz,
  pushed_at    timestamptz
);
CREATE INDEX notifications_recipient_idx ON public.notifications (recipient_id, created_at DESC);
CREATE INDEX notifications_unpushed_idx ON public.notifications (created_at) WHERE pushed_at IS NULL;

-- Row-level security -----------------------------------------------------------
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.families ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.member_pins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.idempotency_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.web_login_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

-- Caller identity and RLS helpers -----------------------------------------------

-- The Clerk user id of the caller. The API sets request.jwt.claims per
-- request transaction after verifying the Clerk session token.
CREATE FUNCTION internal.current_sub() RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')
$$;

CREATE FUNCTION internal.my_family_ids() RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT family_id FROM memberships
  WHERE user_id = internal.current_sub() AND status = 'active'
$$;

CREATE FUNCTION internal.my_membership_ids() RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT id FROM memberships
  WHERE user_id = internal.current_sub() AND status = 'active'
$$;

CREATE FUNCTION internal.is_parent(p_family_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT EXISTS (
    SELECT 1 FROM memberships
    WHERE family_id = p_family_id AND user_id = internal.current_sub()
      AND status = 'active' AND role = 'parent')
$$;

GRANT EXECUTE ON FUNCTION internal.current_sub(), internal.my_family_ids(),
  internal.my_membership_ids(), internal.is_parent(uuid) TO kinomy_user, kinomy_service;

CREATE POLICY users_self ON public.users FOR SELECT TO kinomy_user
  USING (id = internal.current_sub());

CREATE POLICY families_member ON public.families FOR SELECT TO kinomy_user
  USING (id IN (SELECT internal.my_family_ids()));

CREATE POLICY memberships_same_family ON public.memberships FOR SELECT TO kinomy_user
  USING (family_id IN (SELECT internal.my_family_ids()));

CREATE POLICY devices_self ON public.devices FOR SELECT TO kinomy_user
  USING (user_id = internal.current_sub());

CREATE POLICY notifications_self ON public.notifications FOR SELECT TO kinomy_user
  USING (recipient_id IN (SELECT internal.my_membership_ids()));

GRANT SELECT ON public.users, public.families, public.memberships,
  public.devices, public.notifications TO kinomy_user;

-- Internal helpers for api functions --------------------------------------------

-- Errors are raised with a stable snake_case code as the message (SQLSTATE
-- P0001). The API maps codes to HTTP responses.
CREATE FUNCTION internal.fail(p_code text, p_detail text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = p_code, DETAIL = coalesce(p_detail, '');
END $$;

-- Returns the caller's Clerk id, creating the users row on first use
-- (Clerk does not sync users into Postgres; the webhook also upserts).
CREATE FUNCTION internal.require_user() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.current_sub();
BEGIN
  IF v_sub IS NULL THEN
    PERFORM internal.fail('not_authenticated');
  END IF;
  INSERT INTO users (id) VALUES (v_sub) ON CONFLICT (id) DO NOTHING;
  RETURN v_sub;
END $$;

-- The caller's active membership in a family, or not_a_member.
CREATE FUNCTION internal.require_member(p_family_id uuid) RETURNS public.memberships
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.require_user(); m memberships;
BEGIN
  SELECT * INTO m FROM memberships
  WHERE family_id = p_family_id AND user_id = v_sub AND status = 'active';
  IF NOT FOUND THEN
    PERFORM internal.fail('not_a_member');
  END IF;
  RETURN m;
END $$;

CREATE FUNCTION internal.require_parent(p_family_id uuid) RETURNS public.memberships
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE m memberships := internal.require_member(p_family_id);
BEGIN
  IF m.role <> 'parent' THEN
    PERFORM internal.fail('parent_only');
  END IF;
  RETURN m;
END $$;

-- Another active member of the same family, or member_not_found.
CREATE FUNCTION internal.get_member(p_family_id uuid, p_membership_id uuid) RETURNS public.memberships
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE m memberships;
BEGIN
  SELECT * INTO m FROM memberships
  WHERE id = p_membership_id AND family_id = p_family_id AND status = 'active';
  IF NOT FOUND THEN
    PERFORM internal.fail('member_not_found');
  END IF;
  RETURN m;
END $$;

-- Normalizes "$Jake" to "jake" and validates it.
CREATE FUNCTION internal.normalize_handle(p_handle text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := lower(ltrim(btrim(coalesce(p_handle, '')), '$'));
BEGIN
  IF v !~ '^[a-z0-9_]{3,20}$' OR v LIKE 'removed\_%' THEN
    PERFORM internal.fail('invalid_handle', 'Handles are 3-20 letters, numbers or underscores.');
  END IF;
  RETURN v;
END $$;

-- Idempotency.
-- idem_begin returns NULL when the caller should proceed, or the stored result
-- of an earlier call with the same key. A concurrent call with the same key
-- blocks on the primary key until the first commits, then replays its result.
CREATE FUNCTION internal.idem_begin(p_scope text, p_key text, p_fingerprint text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r idempotency_keys;
BEGIN
  IF p_key IS NULL OR char_length(p_key) NOT BETWEEN 8 AND 100 THEN
    PERFORM internal.fail('idempotency_key_required');
  END IF;
  INSERT INTO idempotency_keys (scope, key, fingerprint)
  VALUES (p_scope, p_key, p_fingerprint)
  ON CONFLICT (scope, key) DO NOTHING;
  IF FOUND THEN
    RETURN NULL;
  END IF;
  SELECT * INTO r FROM idempotency_keys WHERE scope = p_scope AND key = p_key;
  IF r.fingerprint <> p_fingerprint THEN
    PERFORM internal.fail('idempotency_key_reused');
  END IF;
  RETURN r.result;
END $$;

CREATE FUNCTION internal.idem_finish(p_scope text, p_key text, p_result jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  UPDATE idempotency_keys SET result = p_result WHERE scope = p_scope AND key = p_key;
  SELECT p_result;
$$;

-- Notifications. Also signals listeners (realtime + push worker).
CREATE FUNCTION internal.notify(
  p_family_id uuid, p_recipient_id uuid, p_kind text, p_title text, p_body text, p_data jsonb DEFAULT '{}'
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_id uuid;
BEGIN
  INSERT INTO notifications (family_id, recipient_id, kind, title, body, data)
  VALUES (p_family_id, p_recipient_id, p_kind, p_title, p_body, coalesce(p_data, '{}'))
  RETURNING id INTO v_id;
  PERFORM pg_notify('kinomy_events', json_build_object(
    'type', 'notification', 'id', v_id, 'family_id', p_family_id, 'membership_id', p_recipient_id)::text);
  RETURN v_id;
END $$;

CREATE FUNCTION internal.notify_parents(
  p_family_id uuid, p_kind text, p_title text, p_body text, p_data jsonb DEFAULT '{}'
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_parent uuid;
BEGIN
  FOR v_parent IN
    SELECT id FROM memberships WHERE family_id = p_family_id AND role = 'parent' AND status = 'active'
  LOOP
    PERFORM internal.notify(p_family_id, v_parent, p_kind, p_title, p_body, p_data);
  END LOOP;
END $$;

-- PIN verification. Call it first inside any action that needs a PIN.
-- Returns NULL when the PIN is right, otherwise an error result that the api
-- function must RETURN (not raise), so the failed-attempt count is committed.
CREATE FUNCTION internal.verify_pin(p_membership_id uuid, p_pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  r member_pins;
  m memberships;
  v_attempts integer;
BEGIN
  SELECT * INTO r FROM member_pins WHERE membership_id = p_membership_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'pin_not_set');
  END IF;

  IF r.locked_until IS NOT NULL AND r.locked_until > now() THEN
    RETURN jsonb_build_object('ok', false, 'error', 'pin_locked', 'locked_until', r.locked_until);
  END IF;

  IF p_pin ~ '^[0-9]{4}$' AND crypt(p_pin, r.pin_hash) = r.pin_hash THEN
    IF r.failed_attempts <> 0 OR r.locked_until IS NOT NULL THEN
      UPDATE member_pins SET failed_attempts = 0, locked_until = NULL, updated_at = now()
      WHERE membership_id = p_membership_id;
    END IF;
    RETURN NULL;
  END IF;

  -- Wrong PIN. An expired lock starts a fresh count.
  v_attempts := CASE WHEN r.locked_until IS NOT NULL THEN 0 ELSE r.failed_attempts END + 1;

  IF v_attempts >= 5 THEN
    UPDATE member_pins
    SET failed_attempts = v_attempts, locked_until = now() + interval '15 minutes', updated_at = now()
    WHERE membership_id = p_membership_id;

    SELECT * INTO m FROM memberships WHERE id = p_membership_id;
    PERFORM internal.notify_parents(
      m.family_id, 'pin_locked', 'PIN locked',
      format('%s entered the wrong PIN 5 times. It''s locked for 15 minutes.', m.display_name),
      jsonb_build_object('membership_id', m.id));
    RETURN jsonb_build_object('ok', false, 'error', 'pin_locked', 'locked_until', now() + interval '15 minutes');
  END IF;

  UPDATE member_pins SET failed_attempts = v_attempts, locked_until = NULL, updated_at = now()
  WHERE membership_id = p_membership_id;
  RETURN jsonb_build_object('ok', false, 'error', 'wrong_pin', 'attempts_left', 5 - v_attempts);
END $$;

CREATE FUNCTION internal.hash_pin(p_pin text) RETURNS text
LANGUAGE plpgsql VOLATILE SET search_path = pg_catalog, public AS $$
BEGIN
  IF p_pin IS NULL OR p_pin !~ '^[0-9]{4}$' THEN
    PERFORM internal.fail('invalid_pin', 'PINs are exactly 4 digits.');
  END IF;
  RETURN crypt(p_pin, gen_salt('bf', 10));
END $$;
