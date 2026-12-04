-- Loaded into kinomy_test only (never a migration). Lets pgTAP files act as a
-- signed-in Clerk user under the same restricted role the API uses.
CREATE SCHEMA IF NOT EXISTS tests;
GRANT USAGE ON SCHEMA tests TO kinomy_user, kinomy_service;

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

-- Named fixtures shared across statements in one test file (rolled back).
CREATE TABLE tests.fx (k text PRIMARY KEY, v jsonb);
GRANT ALL ON tests.fx TO kinomy_user, kinomy_service;

CREATE OR REPLACE FUNCTION tests.put(p_k text, p_v jsonb) RETURNS jsonb
LANGUAGE sql AS $$
  INSERT INTO tests.fx (k, v) VALUES (p_k, p_v) ON CONFLICT (k) DO UPDATE SET v = excluded.v RETURNING v
$$;
CREATE OR REPLACE FUNCTION tests.get(p_k text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT v FROM tests.fx WHERE k = p_k $$;
-- A uuid field of a fixture: tests.id('kim') is kim's membership_id.
CREATE OR REPLACE FUNCTION tests.id(p_k text, p_field text DEFAULT 'membership_id') RETURNS uuid
LANGUAGE sql AS $$ SELECT (v ->> p_field)::uuid FROM tests.fx WHERE k = p_k $$;
CREATE OR REPLACE FUNCTION tests.fam(p_k text) RETURNS uuid
LANGUAGE sql AS $$ SELECT (v ->> 'family_id')::uuid FROM tests.fx WHERE k = p_k $$;

-- Balances read as the superuser, whoever the test is acting as.
CREATE OR REPLACE FUNCTION tests.bal(p_member_key text, p_type public.account_type DEFAULT 'cash') RETURNS bigint
LANGUAGE sql SECURITY DEFINER AS $$
  SELECT balance_cents FROM public.accounts
  WHERE membership_id = (SELECT (v ->> 'membership_id')::uuid FROM tests.fx WHERE k = p_member_key) AND type = p_type
$$;
CREATE OR REPLACE FUNCTION tests.treasury(p_family_key text) RETURNS bigint
LANGUAGE sql SECURITY DEFINER AS $$
  SELECT balance_cents FROM public.accounts
  WHERE family_id = (SELECT (v ->> 'family_id')::uuid FROM tests.fx WHERE k = p_family_key) AND type = 'treasury'
$$;

-- Standard family: parent pat (PIN 1111), kids kim and kai (PIN 1234),
-- second parent sam (PIN 2222). Fixture keys: fam, pat, kim, kai, sam.
CREATE OR REPLACE FUNCTION tests.standard_family(p_prefix text DEFAULT '') RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_tok text;
BEGIN
  PERFORM tests.act_as(p_prefix || 'u_pat');
  PERFORM tests.put(p_prefix || 'fam', tests.ok(api.create_family('Rivera', 'Pat', p_prefix || 'pat', 'America/Chicago')));
  PERFORM tests.put(p_prefix || 'pat', tests.get(p_prefix || 'fam'));
  PERFORM tests.ok(api.set_pin(tests.fam(p_prefix || 'fam'), '1111'));
  FOREACH v_tok IN ARRAY ARRAY['kim', 'kai', 'sam'] LOOP
    PERFORM tests.act_as(p_prefix || 'u_pat');
    PERFORM tests.put('_inv', tests.ok(api.create_invite(tests.fam(p_prefix || 'fam'),
      CASE WHEN v_tok = 'sam' THEN 'parent' ELSE 'kid' END::public.invite_kind)));
    PERFORM tests.act_as(p_prefix || 'u_' || v_tok);
    PERFORM tests.put(p_prefix || v_tok, tests.ok(api.redeem_invite(tests.get('_inv') ->> 'token', initcap(v_tok), p_prefix || v_tok)));
    PERFORM tests.ok(api.set_pin(tests.fam(p_prefix || 'fam'), CASE WHEN v_tok = 'sam' THEN '2222' ELSE '1234' END));
  END LOOP;
  PERFORM tests.act_as_admin();
END $$;

-- A fresh idempotency key.
CREATE OR REPLACE FUNCTION tests.key() RETURNS text
LANGUAGE sql AS $$ SELECT gen_random_uuid()::text $$;

-- Trading -------------------------------------------------------------------------------

-- A tradable instrument (created or reset), returning its id.
CREATE OR REPLACE FUNCTION tests.instrument(
  p_symbol text, p_kind public.instrument_kind DEFAULT 'stock', p_fractionable boolean DEFAULT true
) RETURNS uuid
LANGUAGE sql SECURITY DEFINER AS $$
  INSERT INTO public.instruments (symbol, name, kind, exchange, fractionable, shortable, tradable, feed, vendor_symbol)
  VALUES (p_symbol, p_symbol || ' Inc', p_kind, CASE WHEN p_kind = 'crypto' THEN 'COINBASE' ELSE 'NASDAQ' END,
          p_fractionable, p_kind <> 'crypto', true, CASE WHEN p_kind = 'crypto' THEN 'coinbase' ELSE 'alpaca' END,
          p_symbol)
  ON CONFLICT (symbol) DO UPDATE SET kind = excluded.kind, fractionable = excluded.fractionable,
    shortable = excluded.shortable, tradable = true, feed = excluded.feed
  RETURNING id
$$;

-- One trade, ingested the way the market service does it (as kinomy_service).
-- Restores the caller's role and claims afterwards.
CREATE OR REPLACE FUNCTION tests.tick(p_symbol text, p_price numeric, p_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
  v_role text := current_user;
  v_claims text := current_setting('request.jwt.claims', true);
  r jsonb;
BEGIN
  EXECUTE 'RESET ROLE';
  EXECUTE 'SET LOCAL ROLE kinomy_service';
  r := service.ingest_trades(p_symbol, ARRAY[p_price], ARRAY[p_at], ARRAY[1::numeric], 'stream');
  EXECUTE 'RESET ROLE';
  IF v_role IN ('kinomy_user', 'kinomy_service') THEN
    PERFORM set_config('request.jwt.claims', coalesce(v_claims, ''), true);
    EXECUTE format('SET LOCAL ROLE %I', v_role);
  END IF;
  RETURN r;
END $$;

-- Sets a feed's watermark directly (without processing orders).
CREATE OR REPLACE FUNCTION tests.feed_through(p_feed text, p_at timestamptz) RETURNS void
LANGUAGE sql SECURITY DEFINER AS $$
  INSERT INTO public.feed_watermarks (feed, through) VALUES (p_feed, p_at)
  ON CONFLICT (feed) DO UPDATE SET through = excluded.through
$$;

-- Runs a statement as kinomy_service (the market service's role), then
-- restores the caller's role and claims.
CREATE OR REPLACE FUNCTION tests.as_service(p_sql text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v_role text := current_user;
  v_claims text := current_setting('request.jwt.claims', true);
BEGIN
  EXECUTE 'RESET ROLE';
  EXECUTE 'SET LOCAL ROLE kinomy_service';
  EXECUTE p_sql;
  EXECUTE 'RESET ROLE';
  IF v_role IN ('kinomy_user', 'kinomy_service') THEN
    PERFORM set_config('request.jwt.claims', coalesce(v_claims, ''), true);
    EXECUTE format('SET LOCAL ROLE %I', v_role);
  END IF;
END $$;

-- Places an order as the current user (a kid with PIN 1234) and keeps the
-- result under p_key.
CREATE OR REPLACE FUNCTION tests.place(
  p_key text, p_family_key text, p_symbol text, p_side text, p_type text, p_amount bigint,
  p_qty text, p_limit text DEFAULT NULL, p_stop text DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql AS $$
  SELECT tests.put(p_key, tests.ok(api.place_order(tests.fam(p_family_key), p_symbol, p_side, p_type, p_amount,
    p_qty, p_limit, p_stop, '1234', tests.key())))
$$;

-- The order row behind a fixture placed with tests.place.
CREATE OR REPLACE FUNCTION tests.ord(p_key text) RETURNS public.orders
LANGUAGE sql SECURITY DEFINER AS $$
  SELECT * FROM public.orders WHERE id = (SELECT (v -> 'order' ->> 'id')::uuid FROM tests.fx WHERE k = p_key)
$$;

-- The net amount an order's fill transaction moved on one account type.
CREATE OR REPLACE FUNCTION tests.leg(p_key text, p_type public.account_type) RETURNS bigint
LANGUAGE sql SECURITY DEFINER AS $$
  SELECT coalesce(sum(e.amount_cents), 0)::bigint
  FROM public.entries e JOIN public.accounts a ON a.id = e.account_id
  WHERE e.transaction_id = (tests.ord(p_key)).transaction_id AND a.type = p_type
$$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA tests TO kinomy_user, kinomy_service;

-- pgTAP's own functions must be callable while acting as kinomy_user.
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN
    SELECT p.oid::regprocedure FROM pg_proc p
    JOIN pg_depend d ON d.objid = p.oid AND d.deptype = 'e'
    JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'pgtap'
  LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO kinomy_user, kinomy_service', f);
  END LOOP;
END $$;
