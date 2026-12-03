-- Kids set themselves up by scanning a parent's invite (no account first),
-- and signed-out kids sign back in with one-time codes.
BEGIN;
SELECT plan(40);
SELECT tests.standard_family();
SELECT tests.standard_family('b_');

SELECT tests.act_as('u_pat');
SELECT tests.put('inv', tests.ok(api.create_invite(tests.fam('fam'), 'kid')));
SELECT tests.put('pinv', tests.ok(api.create_invite(tests.fam('fam'), 'parent')));
SELECT tests.act_as_admin();

-- Preview: what the kid's phone shows after scanning ---------------------------------------
SET LOCAL ROLE kinomy_service;
SELECT is(service.preview_invite(tests.get('inv') ->> 'token') ->> 'family_name', 'Rivera', 'preview names the family');
SELECT is(service.preview_invite(tests.get('inv') ->> 'token') ->> 'kind', 'kid', 'and the invite kind');
SELECT throws_ok($$ SELECT service.preview_invite('not-a-real-invite-token') $$, 'P0001', 'invite_invalid', 'unknown invites refused');

-- Check before the server creates a Clerk login ----------------------------------------------
SELECT is(service.check_kid_signup(tests.get('inv') ->> 'token', 'Nia', '$Nia') ->> 'handle', 'nia', 'free handle ok, normalized');
SELECT throws_ok(format('SELECT service.check_kid_signup(%L, %L, %L)', tests.get('inv') ->> 'token', 'Nia', 'kim'),
  'P0001', 'handle_taken', 'taken handle refused up front');
SELECT throws_ok(format('SELECT service.check_kid_signup(%L, %L, %L)', tests.get('inv') ->> 'token', 'Nia', 'no'),
  'P0001', 'invalid_handle', 'bad handle refused up front');
SELECT throws_ok(format('SELECT service.check_kid_signup(%L, %L, %L)', tests.get('inv') ->> 'token', '  ', 'nia'),
  'P0001', 'invalid_name', 'empty name refused up front');
SELECT throws_ok(format('SELECT service.check_kid_signup(%L, %L, %L)', tests.get('pinv') ->> 'token', 'Dee', 'dee'),
  'P0001', 'parent_invite', 'parent invites cannot make kid logins');

-- Creating the kid, after Clerk made the login -------------------------------------------------
SELECT tests.put('nia', service.redeem_invite_as_new_kid(tests.get('inv') ->> 'token', 'u_nia', 'Nia', 'nia'));
SELECT is((tests.get('nia') ->> 'ok')::boolean, true, 'the kid joins');
SELECT is(tests.get('nia') ->> 'family_id', tests.fam('fam')::text, 'the inviting family');
SELECT throws_ok(format('SELECT service.redeem_invite_as_new_kid(%L, %L, %L, %L)', tests.get('inv') ->> 'token', 'u_x', 'X', 'xkid'),
  'P0001', 'invite_used', 'the invite works once');
SELECT throws_ok(format('SELECT service.check_kid_signup(%L, %L, %L)', tests.get('inv') ->> 'token', 'X', 'xkid'),
  'P0001', 'invite_used', 'and the check says so too');
SELECT throws_ok(format('SELECT service.redeem_invite_as_new_kid(%L, %L, %L, %L)', tests.get('pinv') ->> 'token', 'u_x', 'X', 'xkid'),
  'P0001', 'parent_invite', 'parent invites refused here too');
RESET ROLE;
SELECT is((SELECT role::text || '/' || status::text || '/' || display_name || '/' || handle FROM memberships WHERE id = tests.id('nia')),
  'kid/active/Nia/nia', 'Nia is an active kid with the name and handle she chose');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = tests.id('nia')), 2, 'with cash and savings');
SELECT is((SELECT count(*)::int FROM users WHERE id = 'u_nia'), 1, 'her login has a users row');
SELECT is((SELECT count(*)::int FROM member_pins WHERE membership_id = tests.id('nia')), 0, 'she picks her PIN next');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'member_joined'
  AND data ->> 'membership_id' = tests.id('nia')::text), 2, 'both parents are told');

SELECT tests.act_as('u_pat');
SELECT tests.put('inv2', tests.ok(api.create_invite(tests.fam('fam'), 'kid')));
SELECT tests.act_as_admin();
UPDATE invites SET expires_at = now() - interval '1 second' WHERE id = tests.id('inv2', 'invite_id');
SET LOCAL ROLE kinomy_service;
SELECT throws_ok(format('SELECT service.check_kid_signup(%L, %L, %L)', tests.get('inv2') ->> 'token', 'Z', 'zkid'),
  'P0001', 'invite_expired', 'expired invites refused');
RESET ROLE;

SET LOCAL ROLE kinomy_user;
SELECT throws_ok($$ SELECT service.preview_invite('x') $$, '42501', NULL, 'apps cannot preview directly');
SELECT throws_ok($$ SELECT service.redeem_invite_as_new_kid('x', 'u_z', 'Z', 'zkid') $$, '42501', NULL, 'or create kids');
RESET ROLE;

-- Sign-in codes for kids who are signed out or on a new phone --------------------------------
SELECT tests.act_as('u_pat');
SELECT tests.put('c0', tests.ok(api.create_kid_login_code(tests.fam('fam'), tests.id('nia'))));
SELECT ok((tests.get('c0') ->> 'expires_at')::timestamptz BETWEEN now() + interval '9 minutes' AND now() + interval '10 minutes',
  'codes last 10 minutes');
SELECT tests.act_as_admin();
SET LOCAL ROLE kinomy_service;
SELECT is(service.redeem_kid_login_code(tests.get('c0') ->> 'code') ->> 'user_id', 'u_nia', 'the code signs in as the kid');
SELECT throws_ok(format('SELECT service.redeem_kid_login_code(%L)', tests.get('c0') ->> 'code'), 'P0001', 'login_code_used', 'codes work once');
SELECT throws_ok($$ SELECT service.redeem_kid_login_code('not-a-real-code-at-all') $$, 'P0001', 'login_code_invalid', 'unknown codes refused');
SELECT throws_ok($$ SELECT service.redeem_kid_login_code(NULL) $$, 'P0001', 'login_code_invalid', 'missing codes refused');
RESET ROLE;

SELECT tests.act_as('u_pat');
SELECT tests.put('c1', tests.ok(api.create_kid_login_code(tests.fam('fam'), tests.id('kim'))));
SELECT tests.put('c2', tests.ok(api.create_kid_login_code(tests.fam('fam'), tests.id('kim'))));
SELECT tests.act_as_admin();
SET LOCAL ROLE kinomy_service;
SELECT throws_ok(format('SELECT service.redeem_kid_login_code(%L)', tests.get('c1') ->> 'code'), 'P0001', 'login_code_invalid',
  'a new code replaces the old one');
SELECT is(service.redeem_kid_login_code(tests.get('c2') ->> 'code') ->> 'user_id', 'u_kim', 'the newest code works');
RESET ROLE;

SELECT tests.act_as('u_pat');
SELECT tests.put('c3', tests.ok(api.create_kid_login_code(tests.fam('fam'), tests.id('nia'))));
SELECT tests.act_as_admin();
UPDATE kid_login_codes SET expires_at = now() - interval '1 second' WHERE membership_id = tests.id('nia');
SET LOCAL ROLE kinomy_service;
SELECT throws_ok(format('SELECT service.redeem_kid_login_code(%L)', tests.get('c3') ->> 'code'), 'P0001', 'login_code_expired',
  'expired codes refused');
RESET ROLE;

SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.create_kid_login_code(tests.fam('fam'), tests.id('kai')) $$, 'P0001', 'parent_only', 'kids cannot make sign-in codes');
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.create_kid_login_code(tests.fam('fam'), tests.id('sam')) $$, 'P0001', 'kids_only', 'no sign-in codes for parents');
SELECT throws_ok($$ SELECT api.create_kid_login_code(tests.fam('fam'), tests.id('b_kim')) $$, 'P0001', 'member_not_found',
  'or for kids of other families');

-- A login that is a parent anywhere never gets a code (it would hand out a parent session) ----
SELECT tests.put('c4', tests.ok(api.create_kid_login_code(tests.fam('fam'), tests.id('kai'))));
SELECT tests.act_as('b_u_pat');
SELECT tests.put('_pinv', tests.ok(api.create_invite(tests.fam('b_fam'), 'parent')));
SELECT tests.act_as('u_kai');
SELECT tests.ok(api.redeem_invite(tests.get('_pinv') ->> 'token', 'Kai', 'kaiparent'));
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.create_kid_login_code(tests.fam('fam'), tests.id('kai')) $$, 'P0001', 'not_allowed',
  'no code for a login that is a parent elsewhere');
SELECT tests.act_as_admin();
SET LOCAL ROLE kinomy_service;
SELECT throws_ok(format('SELECT service.redeem_kid_login_code(%L)', tests.get('c4') ->> 'code'), 'P0001', 'not_allowed',
  'and an older code stops working');
RESET ROLE;

-- Removed kids ---------------------------------------------------------------------------------
SELECT tests.act_as('u_pat');
SELECT tests.put('c5', tests.ok(api.create_kid_login_code(tests.fam('fam'), tests.id('nia'))));
SELECT tests.ok(api.remove_member(tests.fam('fam'), tests.id('nia'), '1111', tests.key()));
SELECT tests.act_as_admin();
SET LOCAL ROLE kinomy_service;
SELECT throws_ok(format('SELECT service.redeem_kid_login_code(%L)', tests.get('c5') ->> 'code'), 'P0001', 'login_code_invalid',
  'codes of a removed kid stop working');
RESET ROLE;

-- Privacy and cleanup --------------------------------------------------------------------------
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT count(*) FROM kid_login_codes $$, '42501', NULL, 'apps cannot read sign-in codes');
SELECT tests.act_as_admin();
SELECT ok(NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'kid_login_codes' AND column_name IN ('code', 'token')),
  'codes are stored only as hashes');
SELECT ok(NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('create_kid', 'check_new_kid')), 'parent-entered kid setup is gone');
UPDATE kid_login_codes SET expires_at = now() - interval '2 days';
SELECT lives_ok($$ SELECT internal.run_jobs() $$, 'jobs run');
SELECT is((SELECT count(*)::int FROM kid_login_codes), 0, 'old codes are cleaned up');

SELECT * FROM finish();
ROLLBACK;
