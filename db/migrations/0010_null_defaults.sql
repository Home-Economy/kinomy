-- 0010 The API passes every argument (null when omitted), so null means
-- "now" here rather than relying on a SQL default.
CREATE OR REPLACE FUNCTION api.mark_notifications_read(p_family_id uuid, p_up_to timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  UPDATE notifications SET read_at = now()
  WHERE recipient_id = me.id AND read_at IS NULL AND created_at <= coalesce(p_up_to, now());
  RETURN jsonb_build_object('ok', true);
END $$;
