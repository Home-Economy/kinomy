-- Loaded into kinomy_test only (never a migration). Lets pgTAP files act as a
-- signed-in Clerk user under the same restricted role the API uses.
CREATE SCHEMA IF NOT EXISTS tests;
GRANT USAGE ON SCHEMA tests TO kinomy_user;

-- Become a signed-in user: set the Clerk claims and drop to kinomy_user.
CREATE OR REPLACE FUNCTION tests.act_as(p_sub text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', p_sub)::text, true);
  EXECUTE 'SET LOCAL ROLE kinomy_user';
END $$;

-- Back to the superuser with no claims (for setup and inspection).
CREATE OR REPLACE FUNCTION tests.act_as_admin() RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- Raise unless a jsonb result is ok:true; returns it for chaining.
CREATE OR REPLACE FUNCTION tests.ok(p_result jsonb) RETURNS jsonb
LANGUAGE plpgsql AS $$
BEGIN
  IF p_result IS NULL OR (p_result ->> 'ok')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'expected ok result, got %', p_result;
  END IF;
  RETURN p_result;
END $$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA tests TO kinomy_user;

-- pgTAP's own functions must be callable while acting as kinomy_user.
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN
    SELECT p.oid::regprocedure FROM pg_proc p
    JOIN pg_depend d ON d.objid = p.oid AND d.deptype = 'e'
    JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'pgtap'
  LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO kinomy_user', f);
  END LOOP;
END $$;
