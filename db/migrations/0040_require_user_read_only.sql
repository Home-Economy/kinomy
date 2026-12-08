-- require_user() always ran INSERT ... ON CONFLICT DO NOTHING, which Postgres
-- rejects inside a READ ONLY transaction even when the row exists, so every
-- read-only RPC (me, home, activity, ...) failed. Only insert when missing.
CREATE OR REPLACE FUNCTION internal.require_user() RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_sub text := internal.current_sub();
BEGIN
  IF v_sub IS NULL THEN
    PERFORM internal.fail('not_authenticated');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM users WHERE id = v_sub) THEN
    INSERT INTO users (id) VALUES (v_sub) ON CONFLICT (id) DO NOTHING;
  END IF;
  RETURN v_sub;
END $$;
