-- Trading: parent controls, frozen wallets, splits, close-outs, kid removal
-- and order expiry.
BEGIN;
SELECT plan(27);
SELECT tests.standard_family();
UPDATE families SET stocks_enabled = true WHERE id = tests.fam('fam');
UPDATE memberships SET shorting_enabled = true, investing_cap_pct = 100 WHERE id IN (tests.id('kim'), tests.id('kai'));
SELECT tests.instrument(s) FROM unnest(ARRAY['T1','X1','X2','SP','CO1','RK1','RK2','EX1']) s;
SELECT tests.tick(s, 100, now() - interval '1 second') FROM unnest(ARRAY['T1','X1','X2','SP','CO1','RK1','RK2','EX1']) s;
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 100000, NULL, '1111', tests.key()));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 100000, NULL, '1111', tests.key()));

-- Trading off cancels buys, keeps sells --------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.place('t_b', 'fam', 'T1', 'buy', 'market', NULL, '2');
SELECT tests.tick('T1', 100, now() + interval '1 second');
SELECT tests.place('t_lim', 'fam', 'T1', 'buy', 'limit', NULL, '1', '50');
SELECT throws_ok($$ SELECT api.set_trading_controls(tests.fam('fam'), tests.id('kim'), false, NULL, NULL) $$,
  'P0001', 'parent_only', 'kids cannot change controls');
SELECT tests.act_as('u_pat');
SELECT is(tests.ok(api.set_trading_controls(tests.fam('fam'), tests.id('kim'), false, NULL, NULL)) -> 'controls',
  '{"trading_enabled": false, "shorting_enabled": true, "investing_cap_pct": 100}'::jsonb, 'NULLs keep the other controls');
SELECT is((tests.ord('t_lim')).status::text, 'canceled', 'trading off cancels open buys');
SELECT is((tests.ord('t_lim')).cancel_reason, 'trading_disabled', 'with the reason');
SELECT tests.act_as('u_kim');
SELECT is(api.place_order(tests.fam('fam'),'T1','sell','market',NULL,'1',NULL,NULL,'1234',tests.key()) ->> 'ok', 'true',
  'selling is still allowed');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'T1','buy','market',500,NULL,NULL,NULL,'1234',tests.key()) $$,
  'P0001', 'trading_disabled', 'buying is not');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'X2','short','market',NULL,'1',NULL,NULL,'1234',tests.key()) $$,
  'P0001', 'trading_disabled', 'nor is shorting');
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.set_trading_controls(tests.fam('fam'), tests.id('kim'), NULL, NULL, 101) $$,
  'P0001', 'invalid_input', 'the cap is a percentage');
SELECT tests.ok(api.set_trading_controls(tests.fam('fam'), tests.id('kim'), true, NULL, NULL));

-- Frozen: no new orders, but open orders fill and margin calls fire ------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.place('x_lim', 'fam', 'X1', 'buy', 'limit', NULL, '1', '99');
SELECT tests.place('x_s', 'fam', 'X2', 'short', 'market', NULL, '1');
SELECT tests.tick('X2', 100, now() + interval '1 second');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.set_frozen(tests.fam('fam'), tests.id('kim'), true));
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'X1','buy','market',500,NULL,NULL,NULL,'1234',tests.key()) $$,
  'P0001', 'wallet_frozen', 'frozen blocks new orders');
SELECT tests.tick('X1', 98, now() + interval '2 seconds');
SELECT is((tests.ord('x_lim')).status::text, 'filled', 'frozen still fills open orders');
SELECT tests.tick('X2', 130, now() + interval '2 seconds');
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM transactions WHERE kind = 'margin_call' AND metadata ->> 'symbol' = 'X2'), 1,
  'frozen still margin-calls');
UPDATE memberships SET frozen = false WHERE id = tests.id('kim');

-- Split 4-for-1 ------------------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.place('sp_b', 'fam', 'SP', 'buy', 'market', NULL, '1');
SELECT tests.tick('SP', 100, now() + interval '1 second');
SELECT tests.place('sp_s', 'fam', 'SP', 'sell', 'limit', NULL, '1', '200');
SELECT tests.as_service($$ SELECT service.apply_split('SP', (now() AT TIME ZONE 'America/New_York')::date + 1, 4) $$);
SELECT tests.act_as_admin();
SELECT is((SELECT row(quantity, cost_basis_cents)::text FROM positions WHERE membership_id = tests.id('kim')
           AND instrument_id = (SELECT id FROM instruments WHERE symbol = 'SP')), '(4.00000000,10000)', 'split: 4 shares, same basis');
SELECT is((SELECT row(quantity, limit_price)::text FROM orders WHERE id = (tests.ord('sp_s')).id), '(4.00000000,50.00000000)',
  'open order: 4 shares at $50');
SELECT is((SELECT price FROM quotes WHERE instrument_id = (SELECT id FROM instruments WHERE symbol = 'SP')), 25::numeric,
  'pre-split quote adjusted');
SELECT tests.as_service($$ SELECT service.apply_split('SP', (now() AT TIME ZONE 'America/New_York')::date + 1, 4) $$);
SELECT is((SELECT quantity FROM positions WHERE membership_id = tests.id('kim')
           AND instrument_id = (SELECT id FROM instruments WHERE symbol = 'SP')), 4::numeric, 'a second apply changes nothing');
SELECT is((SELECT body FROM notifications WHERE recipient_id = tests.id('kim') AND kind = 'split'),
  'SP split 4-for-1. You now have 4 shares.', 'holders are told');

-- Close-out sells longs and covers shorts at the last price ------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.place('co_b', 'fam', 'CO1', 'buy', 'market', NULL, '1');
SELECT tests.act_as('u_kai');
SELECT tests.place('co_s', 'fam', 'CO1', 'short', 'market', NULL, '1');
SELECT tests.tick('CO1', 110, now() + interval '2 seconds');
SELECT tests.act_as('u_kim');
SELECT tests.place('co_lim', 'fam', 'CO1', 'buy', 'limit', NULL, '1', '50');
SELECT tests.as_service($$ SELECT service.close_out_instrument('CO1', 'delisted') $$);
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM positions WHERE instrument_id = (SELECT id FROM instruments WHERE symbol = 'CO1')), 0,
  'close-out sells longs and covers shorts');
SELECT is((SELECT count(*)::int FROM transactions WHERE kind = 'position_closeout' AND metadata ->> 'symbol' = 'CO1'), 2,
  'both recorded as close-outs');
SELECT is((SELECT (metadata ->> 'price')::numeric FROM transactions WHERE kind = 'position_closeout' AND metadata ->> 'symbol' = 'CO1' LIMIT 1),
  110::numeric, 'at the last price');
SELECT is((tests.ord('co_lim')).cancel_reason, 'delisted', 'open orders canceled');
SELECT is((SELECT tradable FROM instruments WHERE symbol = 'CO1'), false, 'and the instrument is no longer tradable');

-- Removing a kid closes positions first ------------------------------------------------------------
SELECT tests.act_as('u_kai');
SELECT tests.place('rk_b', 'fam', 'RK1', 'buy', 'market', NULL, '1');
SELECT tests.place('rk_s', 'fam', 'RK2', 'short', 'market', NULL, '1');
SELECT tests.tick('RK1', 100, now() + interval '1 second');
SELECT tests.tick('RK2', 100, now() + interval '1 second');
SELECT tests.place('rk_lim', 'fam', 'RK1', 'buy', 'limit', NULL, '1', '10');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.remove_member(tests.fam('fam'), tests.id('kai'), '1111', tests.key()));
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM positions WHERE membership_id = tests.id('kai')), 0, 'removing a kid closes positions first');
SELECT is((tests.ord('rk_lim')).status::text, 'canceled', 'and cancels open orders');
SELECT is((SELECT sum(balance_cents)::bigint FROM accounts WHERE membership_id = tests.id('kai')), 0::bigint,
  'everything swept to the treasury');
SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'ledger consistent');

-- Orders expire after 30 days --------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.place('ex', 'fam', 'EX1', 'buy', 'limit', NULL, '1', '50');
SELECT tests.act_as_admin();
SELECT internal.run_jobs(now() + interval '29 days');
SELECT is((tests.ord('ex')).status::text, 'open', 'still open at 29 days');
SELECT internal.run_jobs(now() + interval '31 days');
SELECT is((tests.ord('ex')).status::text, 'expired', 'orders expire after 30 days');

SELECT * FROM finish();
ROLLBACK;
