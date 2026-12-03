-- Families, invites, PIN management, parent controls.
BEGIN;
SELECT plan(37);

-- Creating a family -------------------------------------------------------------
SELECT tests.act_as('u_alex');
SELECT throws_ok($$ SELECT api.create_family('Rivera', 'Alex', '$alex', 'Mars/Olympus') $$,
  'P0001', 'invalid_timezone', 'time zone must be real');
SELECT throws_ok($$ SELECT api.create_family('Rivera', 'Alex', 'a!', 'America/Chicago') $$,
  'P0001', 'invalid_handle', 'handle must be valid');

CREATE TEMP TABLE fx (k text PRIMARY KEY, v jsonb);
GRANT ALL ON fx TO kinomy_user;
INSERT INTO fx SELECT 'fam', tests.ok(api.create_family('Rivera', 'Alex', '$Alex', 'America/Chicago'));
SELECT is((SELECT count(*)::int FROM families), 1, 'creator sees the new family');
SELECT is((SELECT handle FROM memberships WHERE id = (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'fam')), 'alex',
  '$Alex is normalized to alex');
SELECT is((SELECT role::text FROM memberships WHERE id = (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'fam')), 'parent',
  'creator is a parent');
SELECT is((SELECT type::text FROM accounts WHERE family_id = (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam')), 'treasury',
  'family starts with a treasury');

-- Invites -------------------------------------------------------------------
INSERT INTO fx SELECT 'kidinv', tests.ok(api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), 'kid'));
SELECT ok((SELECT (v->>'expires_at')::timestamptz BETWEEN now() + interval '9 minutes' AND now() + interval '10 minutes'
           FROM fx WHERE k = 'kidinv'), 'kid invites expire in 10 minutes');
SELECT tests.act_as_admin();
SELECT ok((SELECT token_hash = digest((SELECT v->>'token' FROM fx WHERE k = 'kidinv'), 'sha256')
           FROM invites WHERE id = (SELECT (v->>'invite_id')::uuid FROM fx WHERE k = 'kidinv')),
  'only the sha256 of the token is stored');

SELECT tests.act_as('u_kim');
SELECT is((SELECT count(*)::int FROM families), 0, 'before joining, a kid sees nothing');
SELECT throws_ok($$ SELECT api.redeem_invite('not-a-real-token', 'Kim', 'kim') $$, 'P0001', 'invite_invalid', 'unknown token');
INSERT INTO fx SELECT 'kim', tests.ok(api.redeem_invite((SELECT v->>'token' FROM fx WHERE k = 'kidinv'), 'Kim', '$kim'));
SELECT is((SELECT v->>'role' FROM fx WHERE k = 'kim'), 'kid', 'kid invite makes a kid');
SELECT is((SELECT array_agg(type::text ORDER BY type) FROM accounts), ARRAY['cash', 'savings'], 'kid gets Cash and Savings');
SELECT throws_ok(format($$ SELECT api.redeem_invite(%L, 'Kim', 'kim2') $$, (SELECT v->>'token' FROM fx WHERE k = 'kidinv')),
  'P0001', 'invite_used', 'invites are single-use');
SELECT throws_ok($$ SELECT api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), 'kid') $$,
  'P0001', 'parent_only', 'kids cannot invite');

-- Handle collisions, expiry, double-joining.
SELECT tests.act_as('u_alex');
INSERT INTO fx SELECT 'inv2', tests.ok(api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), 'kid'));
SELECT tests.act_as('u_kai');
SELECT throws_ok(format($$ SELECT api.redeem_invite(%L, 'Kai', 'KIM') $$, (SELECT v->>'token' FROM fx WHERE k = 'inv2')),
  'P0001', 'handle_taken', 'handles are unique per family, ignoring case');
SELECT tests.act_as('u_kim');
SELECT throws_ok(format($$ SELECT api.redeem_invite(%L, 'Kim', 'kimmy') $$, (SELECT v->>'token' FROM fx WHERE k = 'inv2')),
  'P0001', 'already_member', 'cannot join the same family twice');
SELECT tests.act_as_admin();
UPDATE invites SET expires_at = now() - interval '1 second' WHERE id = (SELECT (v->>'invite_id')::uuid FROM fx WHERE k = 'inv2');
SELECT tests.act_as('u_kai');
SELECT throws_ok(format($$ SELECT api.redeem_invite(%L, 'Kai', 'kai') $$, (SELECT v->>'token' FROM fx WHERE k = 'inv2')),
  'P0001', 'invite_expired', 'expired invites are refused');

SELECT tests.act_as('u_alex');
INSERT INTO fx SELECT 'inv3', tests.ok(api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), 'kid'));
SELECT tests.act_as('u_kai');
INSERT INTO fx SELECT 'kai', tests.ok(api.redeem_invite((SELECT v->>'token' FROM fx WHERE k = 'inv3'), 'Kai', 'kai'));

-- Second parent.
SELECT tests.act_as('u_alex');
INSERT INTO fx SELECT 'pinv', tests.ok(api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), 'parent'));
SELECT ok((SELECT (v->>'expires_at')::timestamptz > now() + interval '6 days' FROM fx WHERE k = 'pinv'),
  'parent invites (sent by text) last a week');
SELECT tests.act_as('u_sam');
INSERT INTO fx SELECT 'sam', tests.ok(api.redeem_invite((SELECT v->>'token' FROM fx WHERE k = 'pinv'), 'Sam', 'sam'));
SELECT is((SELECT v->>'role' FROM fx WHERE k = 'sam'), 'parent', 'parent invite makes a parent');
SELECT is((SELECT count(*)::int FROM accounts), 5, 'second parent sees treasury and both kids'' accounts');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'member_joined'), 0, 'joiner is not told about themselves');
SELECT tests.act_as('u_alex');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'member_joined'), 3, 'first parent was told about each joiner');

-- me() ------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT is(jsonb_array_length(api.me() -> 'memberships'), 1, 'me lists memberships');
SELECT is((api.me() -> 'memberships' -> 0 ->> 'has_pin')::boolean, false, 'me shows the PIN is not set yet');

-- PIN -------------------------------------------------------------------------
SELECT throws_ok($$ SELECT api.set_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), '12a4') $$,
  'P0001', 'invalid_pin', 'PIN must be 4 digits');
SELECT tests.ok(api.set_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), '1234'));
SELECT is((api.me() -> 'memberships' -> 0 ->> 'has_pin')::boolean, true, 'PIN is set');
SELECT throws_ok($$ SELECT api.set_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), '9999') $$,
  'P0001', 'pin_already_set', 'set_pin cannot overwrite; use change_pin');
SELECT is(api.change_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), '0000', '5678') ->> 'error', 'wrong_pin',
  'changing the PIN needs the old PIN');
SELECT tests.ok(api.change_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), '1234', '5678'));
SELECT tests.act_as_admin();
SELECT is(internal.verify_pin((SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kim'), '5678'), NULL, 'new PIN works');
SELECT is((SELECT failed_attempts FROM member_pins WHERE membership_id = (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kim')),
  0, 'the wrong attempt during change was cleared by the right one');

SELECT tests.act_as('u_kai');
SELECT throws_ok($$ SELECT api.reset_member_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kim')) $$, 'P0001', 'parent_only', 'kids cannot reset PINs');
SELECT tests.act_as('u_alex');
SELECT tests.ok(api.set_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), '1111'));
SELECT throws_ok($$ SELECT api.reset_member_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'sam')) $$, 'P0001', 'kids_only', 'parents cannot reset another parent''s PIN');
SELECT tests.ok(api.reset_member_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kim')));
SELECT tests.act_as('u_kim');
SELECT is((api.me() -> 'memberships' -> 0 ->> 'has_pin')::boolean, false, 'after a reset the kid sets a new PIN');

-- Parent controls -----------------------------------------------------------------
SELECT throws_ok($$ SELECT api.set_frozen((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kai'), true) $$, 'P0001', 'parent_only', 'kids cannot freeze wallets');
SELECT throws_ok($$ SELECT api.update_family((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), NULL, NULL, 2000) $$,
  'P0001', 'parent_only', 'kids cannot set the savings rate');
SELECT tests.act_as('u_alex');
SELECT tests.ok(api.set_frozen((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kai'), true));
SELECT tests.ok(api.set_send_limit((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kai'), 2500));
SELECT tests.ok(api.update_family((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'fam'), NULL, NULL, 450));
SELECT is((SELECT (frozen, daily_send_limit_cents) FROM memberships WHERE id = (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kai')),
  (true, 2500::bigint), 'parent froze the wallet and set a daily limit');
SELECT is((SELECT savings_rate_bps FROM families), 450, 'parent set the savings rate (4.50%)');

SELECT tests.act_as_admin();
SELECT * FROM finish();
ROLLBACK;
