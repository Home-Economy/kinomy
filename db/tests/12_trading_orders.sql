-- Trading: schema, pricing helpers, placing and canceling orders.
BEGIN;
SELECT plan(6);
SELECT tests.standard_family();

-- Schema ----------------------------------------------------------------------------------
SELECT has_table('public', 'orders', 'orders table exists');
SELECT has_table('public', 'positions', 'positions table exists');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = tests.id('kim') AND type = 'investing'), 1, 'kids get an Investing account');
SELECT is((SELECT count(*)::int FROM accounts a JOIN memberships m ON m.id = a.membership_id WHERE m.role = 'parent' AND a.type = 'investing'), 0, 'parents do not');
SELECT is((SELECT stocks_enabled FROM families WHERE id = tests.fam('fam')), false, 'stocks are off by default');
SELECT is((SELECT row(trading_enabled, shorting_enabled, investing_cap_pct)::text FROM memberships WHERE id = tests.id('kim')), '(t,f,50)', 'default controls');

SELECT * FROM finish();
ROLLBACK;
