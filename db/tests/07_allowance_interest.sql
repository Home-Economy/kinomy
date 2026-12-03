-- Allowance schedules and savings interest (daily accrual, monthly payout).
BEGIN;
SELECT plan(27);
SELECT tests.standard_family();

-- Date math -----------------------------------------------------------------------
SELECT is(internal.allowance_after('monthly', NULL, 31, '2027-01-31'), '2027-02-28'::date, 'monthly on the 31st falls back to Feb 28');
SELECT is(internal.allowance_after('monthly', NULL, 31, '2027-02-28'), '2027-03-31'::date, '...and returns to the 31st in March');
SELECT is(internal.allowance_after('weekly', 5, NULL, '2027-01-01'), '2027-01-08'::date, 'weekly adds a week');
SELECT is(internal.allowance_after('biweekly', 5, NULL, '2027-01-01'), '2027-01-15'::date, 'biweekly adds two weeks');
SELECT is(internal.allowance_first('weekly', 5, NULL, '2026-12-03'), '2026-12-04'::date, 'first Friday on/after Thu Dec 3 is Dec 4');
SELECT is(internal.allowance_first('monthly', NULL, 1, '2026-12-03'), '2027-01-01'::date, 'first 1st-of-month after Dec 3 is Jan 1');

-- Allowance -------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.set_allowance(tests.fam('fam'), tests.id('kim'), 1000, 'weekly', 5, NULL) $$,
  'P0001', 'parent_only', 'kids cannot set allowances');
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.set_allowance(tests.fam('fam'), tests.id('kim'), 1000, 'weekly', NULL, NULL) $$,
  'P0001', 'invalid_schedule', 'weekly allowance needs a weekday');
-- $10 every <tomorrow's weekday>.
SELECT tests.ok(api.set_allowance(tests.fam('fam'), tests.id('kim'), 1000, 'weekly',
  ((extract(dow FROM now() AT TIME ZONE 'America/Chicago')::int + 1) % 7)::smallint, NULL));
SELECT is((SELECT next_run_on FROM allowances WHERE kid_id = tests.id('kim')),
  (now() AT TIME ZONE 'America/Chicago')::date + 1, 'first payday is the next matching day');

SELECT tests.act_as_admin();
SELECT is(internal.run_allowances(now()), 0, 'nothing is due today');
SELECT is(internal.run_allowances(now() + interval '1 day'), 1, 'payday pays');
SELECT is(tests.bal('kim'), 1000::bigint, 'kid got $10');
SELECT is(tests.treasury('fam'), -1000::bigint, 'from the treasury');
SELECT is(internal.run_allowances(now() + interval '1 day'), 0, 'running again the same day pays nothing');
SELECT is((SELECT next_run_on FROM allowances WHERE kid_id = tests.id('kim')),
  (now() AT TIME ZONE 'America/Chicago')::date + 8, 'next payday is a week later');
SELECT is(internal.run_allowances(now() + interval '15 days'), 2, 'a job that missed paydays catches up');
SELECT is(tests.bal('kim'), 3000::bigint, 'three paydays, $30');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'allowance_paid' AND recipient_id = tests.id('kim')), 3,
  'the kid is told each time');

-- Changing the amount on payday doesn't pay twice.
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.set_allowance(tests.fam('fam'), tests.id('kim'), 1500, 'weekly',
  ((extract(dow FROM now() AT TIME ZONE 'America/Chicago')::int + 1) % 7)::smallint, NULL));
SELECT tests.act_as_admin();
SELECT is(internal.run_allowances(now() + interval '15 days'), 0, 'editing on a payday that was already paid does not pay again');

SELECT tests.act_as('u_pat');
SELECT tests.ok(api.stop_allowance(tests.fam('fam'), tests.id('kim')));
SELECT tests.act_as_admin();
SELECT is(internal.run_allowances(now() + interval '30 days'), 0, 'stopped allowances do not pay');

SELECT tests.act_as('u_kai');
SELECT is((SELECT count(*)::int FROM allowances), 0, 'siblings cannot see each other''s allowance');

-- Interest ---------------------------------------------------------------------------
-- Kim saves $100 at 5.00%: 10000 * 0.05 / 365 = 1.3698... cents a day.
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.update_family(tests.fam('fam'), NULL, NULL, 500));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 7000, NULL, '1111', tests.key()));
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.move_to_savings(tests.fam('fam'), 10000, tests.key()));

-- Run the jobs on the 2nd of next month (local).
SELECT tests.put('t', to_jsonb((date_trunc('month', now() AT TIME ZONE 'America/Chicago') + interval '1 month 1 day 12 hours')
  AT TIME ZONE 'America/Chicago'));
SELECT tests.act_as_admin();
SELECT internal.accrue_interest((tests.get('t') #>> '{}')::timestamptz);
SELECT is((SELECT count(*)::int FROM interest_accruals WHERE account_id = internal.account_id(tests.id('kim'), 'savings')),
  ((date_trunc('month', now() AT TIME ZONE 'America/Chicago') + interval '1 month')::date
   - (now() AT TIME ZONE 'America/Chicago')::date) + 1,
  'one accrual per day, through yesterday');
SELECT ok((SELECT bool_and(amount BETWEEN 1.369863 AND 1.369864) FROM interest_accruals
           WHERE account_id = internal.account_id(tests.id('kim'), 'savings')), 'each day accrues balance x rate / 365');
SELECT is(internal.accrue_interest((tests.get('t') #>> '{}')::timestamptz), 0, 'accrual is idempotent');

SELECT internal.pay_interest((tests.get('t') #>> '{}')::timestamptz);
SELECT tests.put('accrued', (SELECT to_jsonb(sum(amount)) FROM interest_accruals
  WHERE account_id = internal.account_id(tests.id('kim'), 'savings')
    AND accrual_date < date_trunc('month', (tests.get('t') #>> '{}')::timestamptz AT TIME ZONE 'America/Chicago')::date));
SELECT is(tests.bal('kim', 'savings'), 10000 + floor((tests.get('accrued') #>> '{}')::numeric)::bigint,
  'last month''s interest is paid in whole cents');
SELECT is((SELECT carry_out FROM interest_payouts WHERE account_id = internal.account_id(tests.id('kim'), 'savings')),
  (tests.get('accrued') #>> '{}')::numeric - floor((tests.get('accrued') #>> '{}')::numeric),
  'the fraction of a cent carries over to next month');
SELECT is(internal.pay_interest((tests.get('t') #>> '{}')::timestamptz), 0, 'a month is paid only once');

SELECT * FROM finish();
ROLLBACK;
