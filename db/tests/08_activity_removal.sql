-- Activity feed, removing a kid, admin lookups, service functions, jobs.
BEGIN;
SELECT plan(39);
SELECT tests.standard_family();

-- Some history.
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 2000, 'starter', '1111', tests.key()));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 1000, NULL, '1111', tests.key()));
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 500, 'snacks', '1234', tests.key()));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('sam'), 200, 'thanks', '1234', tests.key()));
SELECT tests.ok(api.move_to_savings(tests.fam('fam'), 300, tests.key()));

-- Kid's feed -------------------------------------------------------------------------
SELECT tests.put('feed', api.activity(tests.fam('fam'), NULL, 30) -> 'items');
SELECT is(jsonb_array_length(tests.get('feed')), 4, 'kim sees her 4 transactions');
SELECT is(tests.get('feed') -> 0 ->> 'kind', 'savings_deposit', 'newest first');
SELECT is(jsonb_build_array(tests.get('feed') -> 0 ->> 'direction', tests.get('feed') -> 0 ->> 'amount_cents'), jsonb_build_array('internal', '300'),
  'a Savings move is internal');
SELECT is(jsonb_build_array(tests.get('feed') -> 1 ->> 'direction', tests.get('feed') -> 1 ->> 'amount_cents', tests.get('feed') -> 1 -> 'to' ->> 'handle'),
  jsonb_build_array('out', '200', 'sam'), 'paying a parent shows which parent');
SELECT is(jsonb_build_array(tests.get('feed') -> 2 ->> 'memo', tests.get('feed') -> 2 -> 'to' ->> 'display_name'), jsonb_build_array('snacks', 'Kai'),
  'sibling payment shows note and recipient');
SELECT is(jsonb_build_array(tests.get('feed') -> 3 ->> 'direction', tests.get('feed') -> 3 -> 'from' ->> 'handle'), jsonb_build_array('in', 'pat'),
  'incoming from a parent');
SELECT is(jsonb_array_length(api.activity(tests.fam('fam'), (tests.get('feed') -> 1 ->> 'seq')::bigint, 30) -> 'items'),
  2, 'paging with a cursor returns the older items only');
SELECT is(jsonb_array_length(api.activity(tests.fam('fam'), NULL, 2) -> 'items'), 2, 'limit is honored');

SELECT tests.act_as('u_kai');
SELECT is(jsonb_array_length(api.activity(tests.fam('fam'), NULL, 30) -> 'items'), 2, 'kai sees only his own');

-- Parent's feed: everything, relative to the treasury.
SELECT tests.act_as('u_sam');
SELECT tests.put('pfeed', api.activity(tests.fam('fam'), NULL, 30) -> 'items');
SELECT is(jsonb_array_length(tests.get('pfeed')), 5, 'parents see all family activity');
SELECT is((SELECT count(*)::int FROM jsonb_array_elements(tests.get('pfeed')) i WHERE i ->> 'direction' = 'in'), 1,
  'money back to the treasury is incoming for parents');
SELECT is((SELECT count(*)::int FROM jsonb_array_elements(tests.get('pfeed')) i WHERE i ->> 'direction' = 'other'), 2,
  'sibling payments and Savings moves are shown as between others');

SELECT tests.standard_family('x_');
SELECT tests.act_as('x_u_pat');
SELECT throws_ok($$ SELECT api.activity(tests.fam('fam'), NULL, 30) $$, 'P0001', 'not_a_member', 'no feed for other families');

-- Admin lookups (password reset, sign out everywhere) ------------------------------------
SELECT tests.act_as('u_kai');
SELECT throws_ok($$ SELECT api.kid_login_id(tests.fam('fam'), tests.id('kim')) $$, 'P0001', 'parent_only',
  'kids cannot look up logins');
SELECT tests.act_as('u_pat');
SELECT is(api.kid_login_id(tests.fam('fam'), tests.id('kim')) ->> 'user_id', 'u_kim', 'a parent gets their kid''s Clerk id');
SELECT throws_ok($$ SELECT api.kid_login_id(tests.fam('fam'), tests.id('sam')) $$, 'P0001', 'kids_only',
  'not another parent''s');
-- A "kid" login that is a parent somewhere else is an adult account: hands off.
SELECT tests.act_as_admin();
UPDATE memberships SET role = 'parent' WHERE id = tests.id('x_kim');
UPDATE memberships SET user_id = 'u_kim' WHERE id = tests.id('x_kim');
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.kid_login_id(tests.fam('fam'), tests.id('kim')) $$, 'P0001', 'not_allowed',
  'cannot reset the login of someone who is a parent elsewhere');
SELECT tests.act_as_admin();
UPDATE memberships SET user_id = 'x_u_kim', role = 'kid' WHERE id = tests.id('x_kim');

-- Removing a kid --------------------------------------------------------------------
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.set_allowance(tests.fam('fam'), tests.id('kim'), 500, 'weekly', 5, NULL));
SELECT tests.put('chore', tests.ok(api.create_chore(tests.fam('fam'), 'Vacuum', 200, 'daily', NULL, tests.id('kim'), NULL, NULL)));
SELECT tests.act_as('u_kai');
SELECT tests.put('req', tests.ok(api.request_money(tests.fam('fam'), tests.id('kim'), 100, NULL, tests.key())));
SELECT tests.put('t_before', to_jsonb(tests.treasury('fam')));

SELECT throws_ok($$ SELECT api.remove_member(tests.fam('fam'), tests.id('kim'), '1234', tests.key()) $$,
  'P0001', 'parent_only', 'kids cannot remove members');
SELECT tests.act_as('u_pat');
SELECT is(api.remove_member(tests.fam('fam'), tests.id('kim'), '0000', tests.key()) ->> 'error', 'wrong_pin',
  'removing a kid needs the parent''s PIN');
SELECT tests.put('rm', tests.ok(api.remove_member(tests.fam('fam'), tests.id('kim'), '1111', tests.key())));
SELECT is((tests.get('rm') ->> 'delete_login')::boolean, true, 'no other family, so the Clerk user should be deleted too');
SELECT is(tests.get('rm') ->> 'user_id', 'u_kim', 'returns the Clerk id to delete');
SELECT is(tests.treasury('fam'), (tests.get('t_before'))::bigint + 1300, 'Cash and Savings were swept back to the treasury');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = tests.id('kim') AND closed_at IS NULL), 0, 'accounts closed');
SELECT is((SELECT (status::text, user_id, display_name) FROM memberships WHERE id = tests.id('kim')),
  ('removed'::text, NULL::text, 'Removed member'::text), 'membership anonymized');
SELECT ok((SELECT handle LIKE 'removed\_%' FROM memberships WHERE id = tests.id('kim')), 'handle freed up and anonymized');
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM users WHERE id = 'u_kim'), 0, 'user row deleted');
SELECT is((SELECT count(*)::int FROM member_pins WHERE membership_id = tests.id('kim')), 0, 'PIN deleted');
SELECT is((SELECT count(*)::int FROM allowances WHERE kid_id = tests.id('kim')), 0, 'allowance deleted');
SELECT is((SELECT status::text FROM money_requests WHERE id = tests.id('req', 'request_id')), 'canceled', 'pending requests canceled');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE assignee_id = tests.id('kim') AND status <> 'canceled'), 0,
  'chores canceled');
SELECT is((SELECT count(*)::int FROM chores WHERE assignee_id = tests.id('kim') AND active), 0, 'assigned chores archived');
SELECT is((SELECT count(*)::int FROM transactions WHERE family_id = tests.fam('fam')) > 0, true, 'ledger history is kept');
SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'ledger still consistent');
SELECT is((SELECT sum(balance_cents)::bigint FROM accounts WHERE family_id = tests.fam('fam')), 0::bigint, 'family still sums to zero');

-- Clerk webhook (service role) -------------------------------------------------------------
SET LOCAL ROLE kinomy_service;
SELECT lives_ok($$ SELECT service.upsert_user('u_new', 'New Person') $$, 'webhook creates users');
SELECT lives_ok($$ SELECT service.upsert_user('u_new', 'Renamed') $$, 'and updates them');
RESET ROLE;
SELECT is((SELECT display_name FROM users WHERE id = 'u_new'), 'Renamed', 'user upserted');
SET LOCAL ROLE kinomy_user;
SELECT throws_ok($$ SELECT service.upsert_user('u_evil', 'x') $$, '42501', NULL, 'app users cannot call service functions');
RESET ROLE;

-- Jobs ------------------------------------------------------------------------------------
SELECT lives_ok($$ SELECT internal.run_jobs() $$, 'the scheduled job runner runs');

SELECT * FROM finish();
ROLLBACK;
