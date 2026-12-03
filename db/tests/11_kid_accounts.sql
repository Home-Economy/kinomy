-- Parent-created kid accounts and QR sign-in codes.
BEGIN;
SELECT plan(36);
SELECT tests.standard_family();
SELECT tests.standard_family('b_');

-- Pre-check, before the server creates the Clerk login ---------------------------------------
SELECT tests.act_as('u_pat');
SELECT is(api.check_new_kid(tests.fam('fam'), '$Nia') ->> 'handle', 'nia', 'parent can add a kid; handle normalized');
SELECT throws_ok($$ SELECT api.check_new_kid(tests.fam('fam'), 'kim') $$, 'P0001', 'handle_taken', 'taken handle refused up front');
SELECT throws_ok($$ SELECT api.check_new_kid(tests.fam('fam'), 'no') $$, 'P0001', 'invalid_handle', 'bad handle refused up front');
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.check_new_kid(tests.fam('fam'), 'other') $$, 'P0001', 'parent_only', 'kids cannot add kids');
SELECT tests.act_as('b_u_pat');
SELECT throws_ok($$ SELECT api.check_new_kid(tests.fam('fam'), 'other') $$, 'P0001', 'not_a_member', 'parents of other families cannot either');

-- Creating, as trusted server code after Clerk made the login --------------------------------
SELECT tests.act_as_admin();
SET LOCAL ROLE kinomy_service;
SELECT tests.put('nia', service.create_kid('u_pat', tests.fam('fam'), 'u_nia', 'Nia', 'nia'));
SELECT is((tests.get('nia') ->> 'ok')::boolean, true, 'service creates the kid');
SELECT ok(length(tests.get('nia') ->> 'code') >= 30, 'and returns a sign-in code');
SELECT ok((tests.get('nia') ->> 'expires_at')::timestamptz BETWEEN now() + interval '9 minutes' AND now() + interval '10 minutes',
  'that lasts 10 minutes');
SELECT throws_ok($$ SELECT service.create_kid('u_kim', tests.fam('fam'), 'u_x', 'X', 'xkid') $$, 'P0001', 'parent_only', 'only parents create kids');
SELECT throws_ok($$ SELECT service.create_kid('b_u_pat', tests.fam('fam'), 'u_x', 'X', 'xkid') $$, 'P0001', 'not_a_member', 'only parents of this family');
SELECT throws_ok($$ SELECT service.create_kid('u_pat', tests.fam('fam'), 'u_y', 'Y', 'kim') $$, 'P0001', 'handle_taken', 'a handle race is still caught');
SELECT throws_ok($$ SELECT service.create_kid('u_pat', tests.fam('fam'), 'u_kai', 'Kai', 'kai2') $$, 'P0001', 'already_member', 'an existing member login is refused');
RESET ROLE;
SELECT is((SELECT role::text || '/' || status::text FROM memberships WHERE id = tests.id('nia')), 'kid/active', 'Nia is an active kid');
SELECT is((SELECT display_name || ' $' || handle FROM memberships WHERE id = tests.id('nia')), 'Nia $nia', 'with her name and handle');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = tests.id('nia')), 2, 'and cash + savings accounts');
SELECT is((SELECT count(*)::int FROM users WHERE id = 'u_nia'), 1, 'her login has a users row');
SELECT is((SELECT count(*)::int FROM notifications WHERE recipient_id = tests.id('sam') AND kind = 'member_joined'
  AND data ->> 'membership_id' = tests.id('nia')::text), 1, 'the other parent is told');
SELECT is((SELECT count(*)::int FROM notifications WHERE recipient_id = tests.id('pat') AND kind = 'member_joined'
  AND data ->> 'membership_id' = tests.id('nia')::text), 0, 'the parent who added her is not');
SET LOCAL ROLE kinomy_user;
SELECT throws_ok($$ SELECT service.create_kid('u_pat', tests.fam('fam'), 'u_z', 'Z', 'zkid') $$, '42501', NULL, 'app users cannot call it');
RESET ROLE;

-- Redeeming ------------------------------------------------------------------------------------
SET LOCAL ROLE kinomy_service;
SELECT is(service.redeem_kid_login_code(tests.get('nia') ->> 'code') ->> 'user_id', 'u_nia', 'the code signs in as the kid');
SELECT throws_ok(format('SELECT service.redeem_kid_login_code(%L)', tests.get('nia') ->> 'code'), 'P0001', 'login_code_used', 'codes work once');
SELECT throws_ok($$ SELECT service.redeem_kid_login_code('not-a-real-code-at-all') $$, 'P0001', 'login_code_invalid', 'unknown codes refused');
SELECT throws_ok($$ SELECT service.redeem_kid_login_code(NULL) $$, 'P0001', 'login_code_invalid', 'missing codes refused');
RESET ROLE;

-- New codes from the kid's page ----------------------------------------------------------------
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
SELECT tests.act_as('u_pat');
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
UPDATE kid_login_codes SET expires_at = now() - interval '2 days';
SELECT lives_ok($$ SELECT internal.run_jobs() $$, 'jobs run');
SELECT is((SELECT count(*)::int FROM kid_login_codes), 0, 'old codes are cleaned up');

SELECT * FROM finish();
ROLLBACK;
