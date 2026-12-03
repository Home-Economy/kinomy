-- Kids set themselves up (user decision, 2026-12-03): the parent only shows a
-- kid invite QR. A signed-out kid scans it, picks a name and handle; the API
-- server creates the kid's Clerk login (no email, no password), then
-- service.redeem_invite_as_new_kid uses up the invite. The kid picks a PIN
-- after signing in. This replaces the parent-entered setup from 0012; the
-- one-time sign-in codes from 0012 stay (signed out, new phone).

DROP FUNCTION service.create_kid(text, uuid, text, text, text);
DROP FUNCTION api.check_new_kid(uuid, text);

-- A usable invite, locked, or invite_invalid / invite_used / invite_expired.
CREATE FUNCTION internal.live_invite(p_token text) RETURNS public.invites
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE inv invites;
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
  RETURN inv;
END $$;

-- What a signed-out phone shows after scanning: which family, kid or parent.
CREATE FUNCTION service.preview_invite(p_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE inv invites := internal.live_invite(p_token);
BEGIN
  RETURN jsonb_build_object('ok', true, 'kind', inv.kind,
    'family_name', (SELECT name FROM families WHERE id = inv.family_id), 'expires_at', inv.expires_at);
END $$;

-- Before creating a Clerk login: invite usable and for a kid, name and handle OK.
CREATE FUNCTION service.check_kid_signup(p_token text, p_display_name text, p_handle text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  inv invites := internal.live_invite(p_token);
  v_handle text;
BEGIN
  IF inv.kind <> 'kid' THEN
    PERFORM internal.fail('parent_invite'); -- parents make their own account, then join
  END IF;
  PERFORM internal.clean_name(p_display_name, 40);
  v_handle := internal.normalize_handle(p_handle);
  IF EXISTS (SELECT 1 FROM memberships WHERE family_id = inv.family_id AND handle = v_handle) THEN
    PERFORM internal.fail('handle_taken');
  END IF;
  RETURN jsonb_build_object('ok', true, 'handle', v_handle);
END $$;

-- After Clerk created p_user_id for this kid: join them and use up the invite.
CREATE FUNCTION service.redeem_invite_as_new_kid(
  p_token text, p_user_id text, p_display_name text, p_handle text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  inv invites := internal.live_invite(p_token);
  m memberships;
  v_parent uuid;
BEGIN
  IF inv.kind <> 'kid' THEN
    PERFORM internal.fail('parent_invite');
  END IF;

  INSERT INTO users (id, display_name)
  VALUES (p_user_id, internal.clean_name(p_display_name, 40))
  ON CONFLICT (id) DO NOTHING;

  m := internal.add_member(inv.family_id, p_user_id, 'kid', p_display_name, p_handle);
  UPDATE invites SET redeemed_at = now(), redeemed_by = m.id WHERE id = inv.id;

  FOR v_parent IN
    SELECT id FROM memberships WHERE family_id = inv.family_id AND role = 'parent' AND status = 'active'
  LOOP
    PERFORM internal.notify(inv.family_id, v_parent, 'member_joined', 'New family member',
      format('%s ($%s) joined the family.', m.display_name, m.handle), jsonb_build_object('membership_id', m.id));
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'family_id', inv.family_id, 'membership_id', m.id);
END $$;

GRANT EXECUTE ON FUNCTION
  service.preview_invite(text),
  service.check_kid_signup(text, text, text),
  service.redeem_invite_as_new_kid(text, text, text, text) TO kinomy_service;
