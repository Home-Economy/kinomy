-- Trading: schema, pricing helpers, placing and canceling orders.
BEGIN;
SELECT plan(34);
SELECT tests.standard_family();

-- Schema ----------------------------------------------------------------------------------
SELECT has_table('public', 'orders', 'orders table exists');
SELECT has_table('public', 'positions', 'positions table exists');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = tests.id('kim') AND type = 'investing'), 1, 'kids get an Investing account');
SELECT is((SELECT count(*)::int FROM accounts a JOIN memberships m ON m.id = a.membership_id WHERE m.role = 'parent' AND a.type = 'investing'), 0, 'parents do not');
SELECT is((SELECT stocks_enabled FROM families WHERE id = tests.fam('fam')), false, 'stocks are off by default');
SELECT is((SELECT row(trading_enabled, shorting_enabled, investing_cap_pct)::text FROM memberships WHERE id = tests.id('kim')), '(t,f,50)', 'default controls');

-- Pricing helpers -------------------------------------------------------------------------
SELECT is(internal.cost_cents(0.33333333, 3.00), 100::bigint, 'cost rounds up: 99.999999 -> 100');
SELECT is(internal.proceeds_cents(0.33333333, 3.00), 99::bigint, 'proceeds round down');
SELECT is(internal.qty_for_cents(500, 231.40), 0.02160760::numeric, '$5 of a $231.40 stock truncates to 8 dp');
SELECT is(internal.reserve_for('buy','market',NULL,2,NULL,100), 21000::bigint, 'qty market buy reserves price +5%');
SELECT is(internal.reserve_for('short','limit',NULL,2,50,100), 5000::bigint, 'short reserves 50% margin at the limit');
SELECT is(internal.reserve_for('sell','market',NULL,2,NULL,100), 0::bigint, 'sells reserve nothing');

-- Placing and canceling -------------------------------------------------------------------
UPDATE families SET stocks_enabled = true WHERE id = tests.fam('fam');
SELECT tests.instrument('AAPL');
SELECT tests.instrument('BTC-USD', 'crypto');
SELECT tests.tick('AAPL', 100, now());
SELECT tests.tick('BTC-USD', 50000, now());
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 10000, NULL, '1111', tests.key()));

SELECT tests.act_as('u_kim');
SELECT is(api.place_order(tests.fam('fam'),'AAPL','buy','market',500,NULL,NULL,NULL,'0000',tests.key()) ->> 'error', 'wrong_pin', 'placing needs the PIN');
SELECT tests.put('o1', tests.ok(api.place_order(tests.fam('fam'),'AAPL','buy','market',500,NULL,NULL,NULL,'1234','k-o1-order')));
SELECT is(api.place_order(tests.fam('fam'),'AAPL','buy','market',500,NULL,NULL,NULL,'1234','k-o1-order'), tests.get('o1'), 'same key replays');
SELECT is((SELECT count(*)::int FROM orders WHERE membership_id = tests.id('kim')), 1, 'replay placed nothing new');
SELECT tests.act_as_admin();
SELECT is(internal.buying_power_cents(tests.id('kim')), 9500::bigint, '$5 reserved');
SELECT is(tests.bal('kim'), 10000::bigint, 'placing moves no money');
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','market',99,NULL,NULL,NULL,'1234',tests.key()) $$, 'P0001', 'below_minimum', '$1 minimum');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','short','market',NULL,'1',NULL,NULL,'1234',tests.key()) $$, 'P0001', 'shorting_disabled', 'shorting is off by default');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'BTC-USD','short','market',NULL,'1',NULL,NULL,'1234',tests.key()) $$, 'P0001', 'crypto_long_only', 'no crypto shorts');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','sell','market',NULL,'1',NULL,NULL,'1234',tests.key()) $$, 'P0001', 'insufficient_position', 'cannot sell what you do not hold');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','limit',NULL,'1',NULL,NULL,'1234',tests.key()) $$, 'P0001', 'invalid_order', 'limit needs a limit price');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','market',NULL,'1e3',NULL,NULL,'1234',tests.key()) $$, 'P0001', 'invalid_order', 'quantities are plain decimals');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','market',6000,NULL,NULL,NULL,'1234',tests.key()) $$, 'P0001', 'over_investing_cap', '50% cap of $100 with $5 already reserved');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','market',20000,NULL,NULL,NULL,'1234',tests.key()) $$, 'P0001', 'insufficient_funds', 'beyond buying power');
SELECT tests.put('lim', tests.ok(api.place_order(tests.fam('fam'),'AAPL','buy','limit',NULL,'0.1','90',NULL,'1234','k-lim-order')));
SELECT is((tests.get('lim') -> 'order' ->> 'expires_at')::timestamptz, now() + interval '30 days', 'limit orders last 30 days');
SELECT is(tests.ok(api.cancel_order(tests.fam('fam'), (tests.get('o1') -> 'order' ->> 'id')::uuid)) -> 'order' ->> 'status', 'canceled', 'kid cancels own order');
SELECT throws_ok(format('SELECT api.cancel_order(%L, %L)', tests.fam('fam'), tests.get('o1') -> 'order' ->> 'id'), 'P0001', 'order_not_open', 'cannot cancel twice');
SELECT tests.act_as('u_kai');
SELECT throws_ok(format('SELECT api.cancel_order(%L, %L)', tests.fam('fam'), tests.get('lim') -> 'order' ->> 'id'),
  'P0001', 'order_not_found', 'a sibling cannot cancel your order');

-- Stocks need the family flag; crypto does not.
SELECT tests.standard_family('b_');
SELECT tests.act_as('b_u_pat');
SELECT tests.ok(api.pay(tests.fam('b_fam'), tests.id('b_kim'), 10000, NULL, '1111', tests.key()));
SELECT tests.act_as('b_u_kim');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('b_fam'),'AAPL','buy','market',500,NULL,NULL,NULL,'1234',tests.key()) $$, 'P0001', 'stocks_disabled', 'stocks need the family flag');
SELECT is(api.place_order(tests.fam('b_fam'),'BTC-USD','buy','market',500,NULL,NULL,NULL,'1234',tests.key()) ->> 'ok', 'true', 'crypto works without it');

-- Parents do not trade.
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','market',500,NULL,NULL,NULL,'1111',tests.key()) $$, 'P0001', 'kid_only', 'parents do not trade');
SELECT ok(tests.ok(api.cancel_order(tests.fam('fam'), (tests.get('lim') -> 'order' ->> 'id')::uuid)) IS NOT NULL,
  'a parent can cancel a kid''s order');

-- Frozen wallets cannot place.
SELECT tests.ok(api.set_frozen(tests.fam('fam'), tests.id('kim'), true));
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'AAPL','buy','market',500,NULL,NULL,NULL,'1234',tests.key()) $$, 'P0001', 'wallet_frozen', 'frozen wallets cannot place orders');

SELECT * FROM finish();
ROLLBACK;
