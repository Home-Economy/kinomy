-- 0003 Families: create, invite, join, me, PIN management, parent controls,
-- devices.
--
-- Every api function that acts in a family takes p_family_id and checks the
-- caller's active membership in it.

CREATE FUNCTION internal.require_timezone(p_tz text) RETURNS text
LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF p_tz IS NULL OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name = p_tz) THEN
    PERFORM internal.fail('invalid_timezone');
  END IF;
  RETURN p_tz;
END $$;

CREATE FUNCTION internal.require_kid(p_family_id uuid, p_membership_id uuid) RETURNS public.memberships
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE m memberships := internal.get_member(p_family_id, p_membership_id);
BEGIN
  IF m.role <> 'kid' THEN
    PERFORM internal.fail('kids_only');
  END IF;
  RETURN m;
END $$;

CREATE FUNCTION internal.clean_name(p_name text, p_max integer) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
BEGIN
  IF char_length(v) NOT BETWEEN 1 AND p_max THEN
    PERFORM internal.fail('invalid_name');
  END IF;
  RETURN v;
END $$;

-- Inserts a membership, turning a duplicate handle into handle_taken.
CREATE FUNCTION internal.add_member(
  p_family_id uuid, p_user_id text, p_role public.member_role, p_display_name text, p_handle text
) RETURNS public.memberships
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE m memberships;
BEGIN
  IF EXISTS (SELECT 1 FROM memberships WHERE family_id = p_family_id AND user_id = p_user_id AND status = 'active') THEN
    PERFORM internal.fail('already_member');
  END IF;
  BEGIN
    INSERT INTO memberships (family_id, user_id, role, handle, display_name)
    VALUES (p_family_id, p_user_id, p_role, internal.normalize_handle(p_handle), internal.clean_name(p_display_name, 40))
    RETURNING * INTO m;
  EXCEPTION WHEN unique_violation THEN
    PERFORM internal.fail('handle_taken');
  END;
  PERFORM internal.create_member_accounts(m);
  RETURN m;
END $$;

-- The signed-in user and their families (for the family switcher).
CREATE FUNCTION api.me() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.require_user();
BEGIN
  RETURN jsonb_build_object(
    'ok', true,
    'user_id', v_sub,
    'memberships', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'membership_id', m.id,
        'family_id', f.id,
        'family_name', f.name,
        'role', m.role,
        'handle', m.handle,
        'display_name', m.display_name,
        'has_pin', EXISTS (SELECT 1 FROM member_pins p WHERE p.membership_id = m.id),
        'frozen', m.frozen) ORDER BY m.created_at)
      FROM memberships m JOIN families f ON f.id = m.family_id
      WHERE m.user_id = v_sub AND m.status = 'active'), '[]'::jsonb));
END $$;

-- The first parent creates the family and its treasury.
CREATE FUNCTION api.create_family(p_name text, p_display_name text, p_handle text, p_timezone text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_sub text := internal.require_user();
  v_family uuid;
  m memberships;
BEGIN
  INSERT INTO families (name, timezone, created_by)
  VALUES (internal.clean_name(p_name, 40), internal.require_timezone(p_timezone), v_sub)
  RETURNING id INTO v_family;
  PERFORM internal.create_treasury(v_family);
  m := internal.add_member(v_family, v_sub, 'parent', p_display_name, p_handle);
  RETURN jsonb_build_object('ok', true, 'family_id', v_family, 'membership_id', m.id);
END $$;

-- Parents rename the family, change its time zone, or set the savings rate.
-- NULL leaves a field unchanged.
CREATE FUNCTION api.update_family(p_family_id uuid, p_name text, p_timezone text, p_savings_rate_bps integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  IF p_savings_rate_bps IS NOT NULL AND p_savings_rate_bps NOT BETWEEN 0 AND 10000 THEN
    PERFORM internal.fail('invalid_rate');
  END IF;
  UPDATE families SET
    name = CASE WHEN p_name IS NULL THEN name ELSE internal.clean_name(p_name, 40) END,
    timezone = CASE WHEN p_timezone IS NULL THEN timezone ELSE internal.require_timezone(p_timezone) END,
    savings_rate_bps = coalesce(p_savings_rate_bps, savings_rate_bps)
  WHERE id = p_family_id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- A single-use invite. Kid invites are shown as a QR code and expire in 10
-- minutes; parent invites are sent by text and last 7 days. The plaintext
-- token is returned once and only its sha256 is stored.
CREATE FUNCTION api.create_invite(p_family_id uuid, p_kind public.invite_kind) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_token text := rtrim(translate(encode(gen_random_bytes(24), 'base64'), '+/', '-_'), '=');
  v_expires timestamptz := now() + CASE p_kind WHEN 'kid' THEN interval '10 minutes' ELSE interval '7 days' END;
  v_id uuid;
BEGIN
  INSERT INTO invites (family_id, kind, token_hash, created_by, expires_at)
  VALUES (p_family_id, p_kind, digest(v_token, 'sha256'), me.id, v_expires)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('ok', true, 'invite_id', v_id, 'token', v_token, 'expires_at', v_expires, 'kind', p_kind);
END $$;

-- Join a family with an invite: membership, handle and accounts in one go.
CREATE FUNCTION api.redeem_invite(p_token text, p_display_name text, p_handle text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_sub text := internal.require_user();
  inv invites;
  m memberships;
  v_parent uuid;
BEGIN
  SELECT * INTO inv FROM invites WHERE token_hash = digest(coalesce(p_token, ''), 'sha256') FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('invite_invalid');
  END IF;
  IF inv.redeemed_at IS NOT NULL THEN
    PERFORM internal.fail('invite_used');
  END IF;
  IF inv.expires_at <= now() THEN
    PERFORM internal.fail('invite_expired');
  END IF;

  m := internal.add_member(inv.family_id, v_sub, inv.kind::text::public.member_role, p_display_name, p_handle);
  UPDATE invites SET redeemed_at = now(), redeemed_by = m.id WHERE id = inv.id;

  FOR v_parent IN
    SELECT id FROM memberships
    WHERE family_id = inv.family_id AND role = 'parent' AND status = 'active' AND id <> m.id
  LOOP
    PERFORM internal.notify(inv.family_id, v_parent, 'member_joined', 'New family member',
      format('%s ($%s) joined the family.', m.display_name, m.handle), jsonb_build_object('membership_id', m.id));
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'family_id', inv.family_id, 'membership_id', m.id, 'role', m.role);
END $$;

-- PIN ----------------------------------------------------------------------------

CREATE FUNCTION api.set_pin(p_family_id uuid, p_pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  INSERT INTO member_pins (membership_id, pin_hash) VALUES (me.id, internal.hash_pin(p_pin))
  ON CONFLICT (membership_id) DO NOTHING;
  IF NOT FOUND THEN
    PERFORM internal.fail('pin_already_set');
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Wrong old PIN counts toward the lockout like any other wrong PIN.
CREATE FUNCTION api.change_pin(p_family_id uuid, p_old_pin text, p_new_pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_hash text := internal.hash_pin(p_new_pin);
  v_err jsonb := internal.verify_pin(me.id, p_old_pin);
BEGIN
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  UPDATE member_pins SET pin_hash = v_hash, failed_attempts = 0, locked_until = NULL, updated_at = now()
  WHERE membership_id = me.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- A parent clears a kid's PIN (also clears a lockout); the kid sets a new one.
CREATE FUNCTION api.reset_member_pin(p_family_id uuid, p_membership_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_membership_id);
BEGIN
  DELETE FROM member_pins WHERE membership_id = kid.id;
  PERFORM internal.notify(p_family_id, kid.id, 'pin_reset', 'PIN reset',
    format('%s reset your PIN. Set a new one to send money.', me.display_name));
  RETURN jsonb_build_object('ok', true);
END $$;

-- Parent controls -------------------------------------------------------------------

CREATE FUNCTION api.set_frozen(p_family_id uuid, p_membership_id uuid, p_frozen boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_membership_id);
BEGIN
  IF p_frozen IS NULL THEN
    PERFORM internal.fail('invalid_value');
  END IF;
  UPDATE memberships SET frozen = p_frozen WHERE id = kid.id;
  IF kid.frozen IS DISTINCT FROM p_frozen THEN
    PERFORM internal.notify(p_family_id, kid.id, CASE WHEN p_frozen THEN 'wallet_frozen' ELSE 'wallet_unfrozen' END,
      CASE WHEN p_frozen THEN 'Wallet frozen' ELSE 'Wallet unfrozen' END,
      CASE WHEN p_frozen THEN format('%s froze your wallet. You can still receive money.', me.display_name)
           ELSE format('%s unfroze your wallet.', me.display_name) END);
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

-- NULL removes the limit.
CREATE FUNCTION api.set_send_limit(p_family_id uuid, p_membership_id uuid, p_limit_cents bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_membership_id);
BEGIN
  IF p_limit_cents < 0 THEN
    PERFORM internal.fail('invalid_amount');
  END IF;
  UPDATE memberships SET daily_send_limit_cents = p_limit_cents WHERE id = kid.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Devices and notifications -------------------------------------------------------------

CREATE FUNCTION api.register_device(p_platform public.device_platform, p_push_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.require_user();
BEGIN
  IF p_push_token IS NULL OR char_length(p_push_token) NOT BETWEEN 1 AND 4096 THEN
    PERFORM internal.fail('invalid_push_token');
  END IF;
  INSERT INTO devices (user_id, platform, push_token) VALUES (v_sub, p_platform, p_push_token)
  ON CONFLICT (push_token) DO UPDATE SET user_id = excluded.user_id, platform = excluded.platform, last_seen_at = now();
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE FUNCTION api.unregister_device(p_push_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.require_user();
BEGIN
  DELETE FROM devices WHERE push_token = p_push_token AND user_id = v_sub;
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE FUNCTION api.mark_notifications_read(p_family_id uuid, p_up_to timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  UPDATE notifications SET read_at = now()
  WHERE recipient_id = me.id AND read_at IS NULL AND created_at <= p_up_to;
  RETURN jsonb_build_object('ok', true);
END $$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO kinomy_user;
