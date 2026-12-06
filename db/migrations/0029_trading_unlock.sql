-- 0029 Trading unlock: one PIN opens trading for 15 minutes.
--
-- api.unlock_trading checks the PIN and hands back a random token; only its
-- SHA-256 is stored. Trading calls accept the token in place of the PIN
-- (internal.trade_auth) until it expires or the kid locks again. The window
-- is fixed at 15 minutes from the PIN, never extended by activity.

CREATE TABLE public.trading_unlocks (
  token_hash    bytea PRIMARY KEY,
  membership_id uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  expires_at    timestamptz NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX trading_unlocks_member_idx ON public.trading_unlocks (membership_id);

CREATE FUNCTION api.unlock_trading(p_family_id uuid, p_pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_err jsonb;
  v_token text;
  v_expires timestamptz := now() + interval '15 minutes';
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kid_only');
  END IF;
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  DELETE FROM trading_unlocks WHERE membership_id = me.id AND expires_at <= now();
  v_token := encode(gen_random_bytes(24), 'hex');
  INSERT INTO trading_unlocks (token_hash, membership_id, expires_at)
  VALUES (digest(v_token, 'sha256'), me.id, v_expires);
  RETURN jsonb_build_object('ok', true, 'unlock_token', v_token, 'expires_at', v_expires);
END $$;

CREATE FUNCTION api.lock_trading(p_family_id uuid, p_unlock_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  IF p_unlock_token IS NOT NULL THEN
    DELETE FROM trading_unlocks WHERE token_hash = digest(p_unlock_token, 'sha256') AND membership_id = me.id;
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

-- NULL when the call may go ahead. A token that is given must be live (a
-- stale one never falls back to the PIN, so the client knows to ask again).
CREATE FUNCTION internal.trade_auth(me public.memberships, p_pin text, p_unlock_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF p_unlock_token IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM trading_unlocks
               WHERE token_hash = digest(p_unlock_token, 'sha256') AND membership_id = me.id AND expires_at > now()) THEN
      RETURN NULL;
    END IF;
    RETURN jsonb_build_object('ok', false, 'error', 'unlock_expired');
  END IF;
  RETURN internal.verify_pin(me.id, p_pin);
END $$;

GRANT EXECUTE ON FUNCTION
  api.unlock_trading(uuid, text),
  api.lock_trading(uuid, text) TO kinomy_user;
