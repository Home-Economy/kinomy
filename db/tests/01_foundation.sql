-- Foundation: roles, privileges, caller identity, PIN checks, idempotency.
BEGIN;
SELECT plan(33);

-- Structure -----------------------------------------------------------------
SELECT has_schema('api');
SELECT has_schema('internal');
SELECT has_table('public', 'users', 'users table');
SELECT has_table('public', 'families', 'families table');
SELECT has_table('public', 'memberships', 'memberships table');
SELECT has_table('public', 'member_pins', 'member_pins table');
SELECT has_table('public', 'invites', 'invites table');
SELECT has_table('public', 'idempotency_keys', 'idempotency_keys table');
SELECT has_table('public', 'web_login_requests', 'web_login_requests table (for later web QR sign-in)');

SELECT is(
  (SELECT count(*)::int FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'schema_migrations'
     AND NOT c.relrowsecurity),
  0, 'every public table has row-level security enabled');

SELECT is(
  (SELECT count(*)::int FROM information_schema.role_table_grants
   WHERE grantee = 'kinomy_user' AND table_schema = 'public' AND privilege_type IN ('INSERT','UPDATE','DELETE','TRUNCATE')),
  0, 'app users cannot write any table directly');

SELECT ok(NOT has_table_privilege('kinomy_user', 'public.member_pins', 'SELECT'), 'app users cannot read PIN hashes');
SELECT ok(NOT has_table_privilege('kinomy_user', 'public.invites', 'SELECT'), 'app users cannot read invite token hashes');
SELECT ok(NOT has_table_privilege('kinomy_user', 'public.idempotency_keys', 'SELECT'), 'app users cannot read idempotency keys');
SELECT ok(NOT has_function_privilege('kinomy_user', 'internal.verify_pin(uuid, text)', 'EXECUTE'), 'app users cannot call verify_pin directly');

-- Caller identity -----------------------------------------------------------
SELECT tests.act_as('user_alice');
SELECT is(internal.current_sub(), 'user_alice', 'current_sub reads the Clerk sub claim');
SELECT tests.act_as_admin();
SELECT is(internal.current_sub(), NULL, 'no claims means no caller');
SELECT throws_ok($$ SELECT internal.require_user() $$, 'P0001', 'not_authenticated', 'require_user rejects anonymous callers');

SELECT set_config('request.jwt.claims', '{"sub":"user_lazy"}', true);
SELECT is(internal.require_user(), 'user_lazy', 'require_user returns the sub');
SELECT ok(EXISTS (SELECT 1 FROM users WHERE id = 'user_lazy'), 'require_user creates the users row lazily');
SELECT lives_ok($$ SELECT internal.require_user() $$, 'require_user is idempotent');

-- PIN checks ----------------------------------------------------------------
SELECT tests.act_as_admin();
INSERT INTO users (id) VALUES ('user_pin');
INSERT INTO families (id, name) VALUES ('00000000-0000-0000-0000-0000000000f1', 'Pin family');
INSERT INTO memberships (id, family_id, user_id, role, handle, display_name)
VALUES ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1', 'user_pin', 'kid', 'pinkid', 'Pin Kid'),
       ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000f1', 'user_lazy', 'parent', 'pinparent', 'Pin Parent');

SELECT is(internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '1234') ->> 'error', 'pin_not_set', 'no PIN set yet');
INSERT INTO member_pins (membership_id, pin_hash) VALUES ('00000000-0000-0000-0000-0000000000a1', crypt('1234', gen_salt('bf', 8)));
SELECT is(internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '1234'), NULL, 'correct PIN passes');
SELECT is(internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '0000') ->> 'attempts_left', '4', 'wrong PIN counts down');
SELECT internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '0000');
SELECT internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '0000');
SELECT internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '0000');
SELECT is(internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '0000') ->> 'error', 'pin_locked', 'fifth wrong PIN locks');
SELECT is(internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '1234') ->> 'error', 'pin_locked', 'even the right PIN is refused while locked');
SELECT ok(
  (SELECT locked_until BETWEEN now() + interval '14 minutes' AND now() + interval '16 minutes'
   FROM member_pins WHERE membership_id = '00000000-0000-0000-0000-0000000000a1'),
  'lock lasts 15 minutes');
SELECT ok(EXISTS (SELECT 1 FROM notifications WHERE recipient_id = '00000000-0000-0000-0000-0000000000a2' AND kind = 'pin_locked'),
  'a parent is notified when a PIN locks');

UPDATE member_pins SET locked_until = now() - interval '1 second' WHERE membership_id = '00000000-0000-0000-0000-0000000000a1';
SELECT is(internal.verify_pin('00000000-0000-0000-0000-0000000000a1', '1234'), NULL, 'right PIN works after the lock expires');
SELECT is((SELECT failed_attempts FROM member_pins WHERE membership_id = '00000000-0000-0000-0000-0000000000a1'), 0, 'success resets the counter');

-- Idempotency ---------------------------------------------------------------
SELECT is(internal.idem_begin('scope1', 'key-0001', 'fp'), NULL, 'first use of a key proceeds');
SELECT internal.idem_finish('scope1', 'key-0001', '{"ok":true,"n":1}');
SELECT is(internal.idem_begin('scope1', 'key-0001', 'fp'), '{"ok":true,"n":1}'::jsonb, 'reused key replays the stored result');
SELECT throws_ok($$ SELECT internal.idem_begin('scope1', 'key-0001', 'other') $$, 'P0001', 'idempotency_key_reused', 'same key with different parameters is rejected');

SELECT * FROM finish();
ROLLBACK;
