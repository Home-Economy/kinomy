-- api.home: everything the home screen needs in one call.
BEGIN;
SELECT plan(14);
SELECT tests.standard_family();

SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 2000, NULL, '1111', tests.key()));
SELECT tests.ok(api.update_family(tests.fam('fam'), NULL, NULL, 400));
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 200, NULL, '1234', tests.key()));
SELECT tests.ok(api.move_to_savings(tests.fam('fam'), 500, tests.key()));
SELECT tests.ok(api.request_money(tests.fam('fam'), tests.id('kai'), 100, NULL, tests.key()));
SELECT tests.act_as('u_kai');
SELECT tests.ok(api.request_money(tests.fam('fam'), tests.id('kim'), 300, NULL, tests.key()));

SELECT tests.act_as('u_kim');
SELECT tests.put('h', api.home(tests.fam('fam')));
SELECT is(tests.get('h') -> 'family' ->> 'name', 'Rivera', 'family name for the switcher');
SELECT is((tests.get('h') -> 'family' ->> 'savings_rate_bps')::int, 400, 'savings rate for the Savings tile');
SELECT is(tests.get('h') -> 'me' ->> 'role', 'kid', 'my role');
SELECT is((tests.get('h') -> 'balances' ->> 'cash_cents')::bigint, 1300::bigint, 'Cash balance');
SELECT is((tests.get('h') -> 'balances' ->> 'savings_cents')::bigint, 500::bigint, 'Savings balance');
SELECT is((tests.get('h') -> 'balances' ->> 'week_change_cents')::bigint, 1800::bigint,
  'this week: +$20 in, -$2 out; moving to Savings is not a change');
SELECT ok(tests.get('h') -> 'balances' -> 'treasury_cents' = 'null'::jsonb, 'kids never see the treasury');
SELECT is(jsonb_array_length(tests.get('h') -> 'members'), 4, 'family members for Pay / Request');
SELECT is(jsonb_array_length(tests.get('h') -> 'requests_incoming'), 1, 'requests waiting on me');
SELECT is(jsonb_array_length(tests.get('h') -> 'requests_outgoing'), 1, 'requests I sent');
SELECT is((tests.get('h') ->> 'unread_notifications')::int, 2, 'unread count for the bell');

SELECT tests.act_as('u_pat');
SELECT tests.put('hp', api.home(tests.fam('fam')));
SELECT is((tests.get('hp') -> 'balances' ->> 'treasury_cents')::bigint, -2000::bigint,
  'parents get the treasury total (shown as ∞; the total is how much was printed)');
SELECT ok(tests.get('hp') -> 'balances' -> 'cash_cents' = 'null'::jsonb, 'parents have no Cash');

SELECT tests.standard_family('x_');
SELECT tests.act_as('x_u_pat');
SELECT throws_ok($$ SELECT api.home(tests.fam('fam')) $$, 'P0001', 'not_a_member', 'other families get nothing');

SELECT * FROM finish();
ROLLBACK;
