-- A kid in two households. Neither family's parents can see the other family.
BEGIN;
SELECT plan(18);

CREATE TEMP TABLE fx (k text PRIMARY KEY, v jsonb);
GRANT ALL ON fx TO kinomy_user;

-- Family A (parent ana), family B (parent ben). Kid kit joins both.
SELECT tests.act_as('u_ana');
INSERT INTO fx SELECT 'a', tests.ok(api.create_family('Mom''s', 'Ana', 'ana', 'America/New_York'));
INSERT INTO fx SELECT 'ainv', tests.ok(api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a'), 'kid'));
SELECT tests.act_as('u_ben');
INSERT INTO fx SELECT 'b', tests.ok(api.create_family('Dad''s', 'Ben', 'ben', 'America/Los_Angeles'));
INSERT INTO fx SELECT 'binv', tests.ok(api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'b'), 'kid'));
SELECT tests.act_as('u_kit');
INSERT INTO fx SELECT 'kit_a', tests.ok(api.redeem_invite((SELECT v->>'token' FROM fx WHERE k = 'ainv'), 'Kit', 'kit'));
INSERT INTO fx SELECT 'kit_b', tests.ok(api.redeem_invite((SELECT v->>'token' FROM fx WHERE k = 'binv'), 'Kit', 'kitty'));

-- Give Kit money in both families.
SELECT tests.act_as_admin();
SELECT internal.post_transaction((SELECT (v->>'family_id')::uuid FROM fx WHERE k = f), 'parent_send', NULL, 'seed',
  ARRAY[internal.treasury_id((SELECT (v->>'family_id')::uuid FROM fx WHERE k = f)),
        internal.account_id((SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kit_' || f), 'cash')],
  ARRAY[-amt, amt]::bigint[])
FROM (VALUES ('a', 700), ('b', 300)) s(f, amt);

-- The kid sees both lives, separately.
SELECT tests.act_as('u_kit');
SELECT is(jsonb_array_length(api.me() -> 'memberships'), 2, 'one login, two memberships');
SELECT is((SELECT count(*)::int FROM families), 2, 'kid sees both families');
SELECT is((SELECT count(*)::int FROM accounts), 4, 'kid has Cash and Savings in each family');
SELECT is((SELECT sum(balance_cents)::int FROM accounts WHERE family_id = (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a')), 700,
  'family A balance is separate');
SELECT is((SELECT sum(balance_cents)::int FROM accounts WHERE family_id = (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'b')), 300,
  'family B balance is separate');

-- Parent A sees only family A.
SELECT tests.act_as('u_ana');
SELECT is((SELECT count(*)::int FROM families), 1, 'parent A sees one family');
SELECT is((SELECT count(*)::int FROM memberships WHERE family_id = (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'b')), 0,
  'parent A sees no family B members');
SELECT is((SELECT count(*)::int FROM memberships WHERE user_id = 'u_kit'), 1, 'parent A sees only Kit''s family A membership');
SELECT is((SELECT count(*)::int FROM accounts WHERE family_id <> (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a')), 0,
  'parent A sees no family B accounts');
SELECT is((SELECT count(*)::int FROM transactions WHERE family_id <> (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a')), 0,
  'parent A sees no family B transactions');
SELECT is((SELECT count(*)::int FROM entries WHERE family_id <> (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a')), 0,
  'parent A sees no family B entries');
SELECT is((SELECT count(*)::int FROM notifications WHERE family_id <> (SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a')), 0,
  'parent A sees no family B notifications');
SELECT is((SELECT count(*)::int FROM users WHERE id <> 'u_ana'), 0, 'parents see only their own user row');

-- Parent A cannot act on family B.
SELECT throws_ok($$ SELECT api.set_frozen((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'b'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kit_b'), true) $$, 'P0001', 'not_a_member', 'cannot act in family B');
SELECT throws_ok($$ SELECT api.set_frozen((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kit_b'), true) $$, 'P0001', 'member_not_found',
  'cannot reach Kit''s family B membership through family A');
SELECT throws_ok($$ SELECT api.create_invite((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'b'), 'kid') $$,
  'P0001', 'not_a_member', 'cannot invite into family B');
SELECT throws_ok($$ SELECT api.reset_member_pin((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'b'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kit_b')) $$, 'P0001', 'not_a_member', 'cannot reset Kit''s family B PIN');

-- Freezing Kit in A doesn't touch B.
SELECT tests.ok(api.set_frozen((SELECT (v->>'family_id')::uuid FROM fx WHERE k = 'a'),
  (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kit_a'), true));
SELECT tests.act_as_admin();
SELECT is((SELECT frozen FROM memberships WHERE id = (SELECT (v->>'membership_id')::uuid FROM fx WHERE k = 'kit_b')), false,
  'controls in one family never touch the other');

SELECT * FROM finish();
ROLLBACK;
