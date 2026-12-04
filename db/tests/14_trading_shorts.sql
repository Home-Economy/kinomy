-- Trading: shorts, covers and margin calls. Every order is placed at T
-- (now() is fixed); each scenario has its own symbol.
BEGIN;
SELECT plan(26);
SELECT tests.standard_family();
UPDATE families SET stocks_enabled = true WHERE id = tests.fam('fam');
UPDATE memberships SET shorting_enabled = true, investing_cap_pct = 100 WHERE id = tests.id('kim');
SELECT tests.instrument(s) FROM unnest(ARRAY['A1','B1','C2','D1','E1','E2','F1']) s;
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 10000, NULL, '1111', tests.key()));
SELECT tests.act_as('u_kim');

-- Opening a short takes 50% margin; covering with a gain ----------------------------------------
SELECT tests.tick('A1', 100, now() - interval '1 second');
SELECT tests.place('a_s', 'fam', 'A1', 'short', 'market', NULL, '1');
SELECT tests.tick('A1', 100, now() + interval '1 second');
SELECT is(tests.bal('kim'), 5000::bigint, 'short open takes 50% margin from Cash');
SELECT is(tests.bal('kim', 'investing'), 5000::bigint, 'margin is held in Investing');
SELECT tests.act_as_admin();
SELECT is((SELECT row(quantity, entry_value_cents, margin_cents)::text FROM positions
           WHERE membership_id = tests.id('kim') AND instrument_id = (SELECT id FROM instruments WHERE symbol = 'A1')),
  '(-1.00000000,10000,5000)', 'position is -1 with $100 proceeds held and $50 margin');
SELECT tests.act_as('u_kim');
SELECT tests.place('a_c', 'fam', 'A1', 'cover', 'limit', NULL, '1', '80');
SELECT tests.tick('A1', 80, now() + interval '2 seconds');
SELECT is(tests.bal('kim'), 12000::bigint, 'cover with gain: margin back plus $20');
SELECT is(tests.leg('a_c', 'treasury'), -2000::bigint, 'the gain comes from the treasury');
SELECT is(tests.bal('kim', 'investing'), 0::bigint, 'Investing empty again');

-- Covering with a loss -----------------------------------------------------------------------------
SELECT tests.tick('B1', 100, now() - interval '1 second');
SELECT tests.place('b_s', 'fam', 'B1', 'short', 'market', NULL, '1');
SELECT tests.tick('B1', 100, now() + interval '1 second');
SELECT tests.place('b_c', 'fam', 'B1', 'cover', 'stop', NULL, '1', NULL, '110');
SELECT tests.tick('B1', 110, now() + interval '2 seconds');
SELECT is(tests.leg('b_c', 'cash'), 4000::bigint, 'cover with loss: $50 margin minus $10 back');
SELECT is(tests.leg('b_c', 'treasury'), 1000::bigint, 'the loss goes to the treasury');
SELECT is(tests.bal('kim'), 11000::bigint, 'net: lost $10');

-- Margin calls -------------------------------------------------------------------------------------
SELECT tests.tick('C2', 100, now() - interval '1 second');
SELECT tests.place('c_s', 'fam', 'C2', 'short', 'market', NULL, '1');
SELECT tests.tick('C2', 100, now() + interval '1 second');
SELECT tests.place('c_c', 'fam', 'C2', 'cover', 'limit', NULL, '1', '90');
SELECT tests.tick('C2', 120.96, now() + interval '2 seconds');
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM positions WHERE instrument_id = (SELECT id FROM instruments WHERE symbol = 'C2')), 1,
  'no margin call at 124% coverage');
SELECT tests.put('c_cash', to_jsonb(tests.bal('kim')));
SELECT tests.tick('C2', 125.01, now() + interval '3 seconds');
SELECT is((SELECT count(*)::int FROM positions WHERE instrument_id = (SELECT id FROM instruments WHERE symbol = 'C2')), 0,
  'margin call below 120% closes the short');
SELECT is((SELECT count(*)::int FROM transactions WHERE kind = 'margin_call' AND metadata ->> 'symbol' = 'C2'), 1,
  'recorded as a margin call');
SELECT is(tests.bal('kim') - (tests.get('c_cash'))::text::bigint, 2499::bigint, 'margin minus the $25.01 loss comes back');
SELECT is((tests.ord('c_c')).status::text, 'canceled', 'margin call cancels open covers');
SELECT is((tests.ord('c_c')).cancel_reason, 'margin_call', 'with the reason');
SELECT is((SELECT body FROM notifications WHERE recipient_id = tests.id('kim') AND kind = 'margin_call'),
  'C2 rose past your short''s limit, so it was bought back. You lost $25.01.', 'the kid is told');

-- A gap past the margin: the treasury absorbs it ------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.tick('D1', 100, now() - interval '1 second');
SELECT tests.place('d_s', 'fam', 'D1', 'short', 'market', NULL, '1');
SELECT tests.tick('D1', 100, now() + interval '1 second');
SELECT tests.act_as_admin();
SELECT tests.put('d_cash', to_jsonb(tests.bal('kim')));
SELECT tests.put('d_treasury', to_jsonb(tests.treasury('fam')));
SELECT tests.tick('D1', 170, now() + interval '2 seconds');
SELECT is(tests.bal('kim'), (tests.get('d_cash'))::text::bigint, 'gap past margin: kid Cash unchanged');
SELECT is(tests.bal('kim', 'investing'), 0::bigint, 'margin gone');
SELECT is(tests.treasury('fam') - (tests.get('d_treasury'))::text::bigint, 5000::bigint, 'treasury takes the margin and absorbs the rest');
SELECT is((SELECT sum(amount_cents)::bigint FROM entries WHERE family_id = tests.fam('fam')), 0::bigint, 'all entries balance');

-- Longs and shorts don't mix ---------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.tick('E1', 100, now() - interval '1 second');
SELECT tests.tick('E2', 10, now() - interval '1 second');
SELECT tests.place('e1', 'fam', 'E1', 'buy', 'market', 500, NULL);
SELECT tests.place('e2', 'fam', 'E2', 'short', 'market', NULL, '1');
SELECT tests.tick('E1', 100, now() + interval '1 second');
SELECT tests.tick('E2', 10, now() + interval '1 second');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'E1','short','market',NULL,'1',NULL,NULL,'1234',tests.key()) $$,
  'P0001', 'has_long_position', 'cannot short with a long held');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'E2','buy','market',500,NULL,NULL,NULL,'1234',tests.key()) $$,
  'P0001', 'has_short_position', 'cannot buy with a short held');
SELECT throws_ok($$ SELECT api.place_order(tests.fam('fam'),'E2','cover','market',NULL,'0.5',NULL,NULL,'1234',tests.key()) $$,
  'P0001', 'whole_shares_only', 'shorts are whole shares');

-- Partial cover is pro rata ------------------------------------------------------------------------------
SELECT tests.tick('F1', 10, now() - interval '1 second');
SELECT tests.place('f_s', 'fam', 'F1', 'short', 'market', NULL, '2');
SELECT tests.tick('F1', 10, now() + interval '1 second');
SELECT tests.place('f_c', 'fam', 'F1', 'cover', 'limit', NULL, '1', '10');
SELECT tests.tick('F1', 10, now() + interval '2 seconds');
SELECT is(tests.leg('f_c', 'cash'), 500::bigint, 'half the margin comes back');
SELECT tests.act_as_admin();
SELECT is((SELECT row(quantity, entry_value_cents, margin_cents)::text FROM positions
           WHERE membership_id = tests.id('kim') AND instrument_id = (SELECT id FROM instruments WHERE symbol = 'F1')),
  '(-1.00000000,1000,500)', 'partial cover is pro rata');
SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'cached balances match entries');

SELECT * FROM finish();
ROLLBACK;
