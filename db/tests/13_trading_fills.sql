-- Trading: long fills and the fair-fill rule. now() is the same moment (T)
-- for the whole file, so every order is placed at T; each scenario uses its
-- own symbol so their ticks don't mix.
BEGIN;
SELECT plan(38);
SELECT tests.standard_family();
UPDATE families SET stocks_enabled = true WHERE id = tests.fam('fam');
UPDATE memberships SET investing_cap_pct = 100 WHERE id IN (tests.id('kim'), tests.id('kai'));
SELECT tests.instrument(s) FROM unnest(ARRAY['M1','M2','M3','M4','M5','L1','S1','G1','G2','P1','F1','C1']) s;
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 200000, NULL, '1111', tests.key()));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 10000, NULL, '1111', tests.key()));

-- Market order fills at the last trade at placement ------------------------------------------
SELECT tests.tick('M1', 100, now() - interval '5 seconds');
SELECT tests.act_as('u_kim');
SELECT tests.place('m1', 'fam', 'M1', 'buy', 'market', 500, NULL);
SELECT tests.tick('M1', 101, now() + interval '1 second');
SELECT is((tests.ord('m1')).status::text, 'filled', 'market order filled once the feed passed placement');
SELECT is((tests.ord('m1')).fill_price, 100::numeric, 'at the last trade at placement, not the later one');
SELECT is((tests.ord('m1')).fill_quantity, 0.05::numeric, '$5 at $100 = 0.05 shares');
SELECT is(tests.leg('m1', 'cash'), -500::bigint, 'Cash paid $5');
SELECT is(tests.leg('m1', 'investing'), 500::bigint, 'Investing holds the $5 cost');
SELECT is((tests.ord('m1')).reserve_cents, 0::bigint, 'reservation released');

-- Stale last trade waits for the next trade -------------------------------------------------
SELECT tests.tick('M2', 100, now() - interval '60 seconds');
SELECT tests.place('m2', 'fam', 'M2', 'buy', 'market', 500, NULL);
SELECT tests.as_service(format('SELECT service.try_fill_order(%L)', (tests.ord('m2')).id));
SELECT is((tests.ord('m2')).status::text, 'open', 'a 60 s old last trade is not used');
SELECT tests.tick('M2', 102, now() + interval '2 seconds');
SELECT is((tests.ord('m2')).fill_price, 102::numeric, 'filled at the first trade after placement');

-- Placed while the market was closed --------------------------------------------------------
SELECT tests.tick('M3', 100, now() - interval '16 hours');
SELECT tests.place('m3', 'fam', 'M3', 'buy', 'market', 500, NULL);
SELECT is((tests.ord('m3')).status::text, 'open', 'closed-market order waits');
SELECT tests.tick('M3', 105, now() + interval '10 hours');
SELECT is((tests.ord('m3')).fill_price, 105::numeric, 'closed-market order fills at first trade after placement');

-- A delayed feed: wait for the watermark ------------------------------------------------------
SELECT tests.tick('M4', 100, now() - interval '2 seconds');
SELECT tests.feed_through('alpaca', now() - interval '1 second');
SELECT tests.place('m4', 'fam', 'M4', 'buy', 'market', 500, NULL);
SELECT tests.as_service(format('SELECT service.try_fill_order(%L)', (tests.ord('m4')).id));
SELECT is((tests.ord('m4')).status::text, 'open', 'delayed feed waits for the watermark');
SELECT tests.as_service($$ SELECT service.feed_heartbeat('alpaca', now() + interval '1 second') $$);
SELECT is((tests.ord('m4')).fill_price, 100::numeric, 'heartbeat past placement fills at the last trade');

-- Limit buy fills at or better --------------------------------------------------------------
SELECT tests.tick('L1', 100, now() - interval '1 second');
SELECT tests.place('l1', 'fam', 'L1', 'buy', 'limit', NULL, '1', '99');
SELECT tests.tick('L1', 100, now() + interval '1 second');
SELECT is((tests.ord('l1')).status::text, 'open', 'limit buy waits above the limit');
SELECT tests.tick('L1', 98.50, now() + interval '2 seconds');
SELECT is((tests.ord('l1')).fill_price, 98.50::numeric, 'limit buy fills at or better');
SELECT is(tests.leg('l1', 'cash'), -9850::bigint, 'paid the fill price, not the limit');

-- Stop sell triggers when crossed -------------------------------------------------------------
SELECT tests.tick('S1', 100, now() - interval '1 second');
SELECT tests.place('s1b', 'fam', 'S1', 'buy', 'market', NULL, '1');
SELECT tests.tick('S1', 100, now() + interval '1 second');
SELECT tests.place('s1', 'fam', 'S1', 'sell', 'stop', NULL, '1', NULL, '95');
SELECT tests.tick('S1', 96, now() + interval '3 seconds');
SELECT is((tests.ord('s1')).status::text, 'open', 'stop not crossed yet');
SELECT tests.tick('S1', 94, now() + interval '4 seconds');
SELECT is((tests.ord('s1')).fill_price, 94::numeric, 'stop sell fills at the crossing trade');

-- Gains come from the treasury, losses go to it -------------------------------------------------
SELECT tests.tick('G1', 100, now() - interval '1 second');
SELECT tests.place('g1b', 'fam', 'G1', 'buy', 'market', NULL, '1');
SELECT tests.tick('G1', 100, now() + interval '1 second');
SELECT is(tests.leg('g1b', 'cash'), -10000::bigint, 'bought 1 at $100');
SELECT tests.place('g1s', 'fam', 'G1', 'sell', 'limit', NULL, '1', '110');
SELECT tests.tick('G1', 110, now() + interval '2 seconds');
SELECT is(tests.leg('g1s', 'cash'), 11000::bigint, 'sell gain: Cash gets $110');
SELECT is(tests.leg('g1s', 'investing'), -10000::bigint, 'the basis leaves Investing');
SELECT is(tests.leg('g1s', 'treasury'), -1000::bigint, 'sell gain comes from the treasury');

SELECT tests.tick('G2', 100, now() - interval '1 second');
SELECT tests.place('g2b', 'fam', 'G2', 'buy', 'market', NULL, '1');
SELECT tests.tick('G2', 100, now() + interval '1 second');
SELECT tests.place('g2s', 'fam', 'G2', 'sell', 'stop', NULL, '1', NULL, '90');
SELECT tests.tick('G2', 90, now() + interval '2 seconds');
SELECT is(tests.leg('g2s', 'cash'), 9000::bigint, 'sell loss: Cash gets $90');
SELECT is(tests.leg('g2s', 'treasury'), 1000::bigint, 'sell loss goes to the treasury');

-- Partial sells move basis pro rata ---------------------------------------------------------------
SELECT tests.tick('P1', 100, now() - interval '1 second');
SELECT tests.place('p1b', 'fam', 'P1', 'buy', 'market', NULL, '3');
SELECT tests.tick('P1', 100, now() + interval '1 second');
SELECT tests.place('p1s', 'fam', 'P1', 'sell', 'limit', NULL, '1', '100');
SELECT tests.tick('P1', 100, now() + interval '2 seconds');
SELECT is(tests.leg('p1s', 'investing'), -10000::bigint, 'one third of the basis leaves');
SELECT tests.act_as_admin();
SELECT is((SELECT row(quantity, cost_basis_cents)::text FROM positions WHERE membership_id = tests.id('kim')
           AND instrument_id = (SELECT id FROM instruments WHERE symbol = 'P1')), '(2.00000000,20000)', 'partial sell keeps 2 shares and $200 basis');
SELECT is((SELECT count(*)::int FROM positions WHERE membership_id = tests.id('kim')
           AND instrument_id IN (SELECT id FROM instruments WHERE symbol IN ('G1', 'G2', 'S1'))), 0, 'closed positions are deleted');

-- Cash spent after placing: the fill is canceled, Cash never goes negative ---------------------------
SELECT tests.tick('F1', 100, now() - interval '1 second');
SELECT tests.act_as('u_kai');
SELECT tests.place('f1', 'fam', 'F1', 'buy', 'limit', NULL, '1', '100');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.charge(tests.fam('fam'), tests.id('kai'), 5000, 'spent at the store', '1111', tests.key()));
SELECT tests.tick('F1', 100, now() + interval '1 second');
SELECT is((tests.ord('f1')).status::text, 'canceled', 'fill cancels when cash was spent');
SELECT is((tests.ord('f1')).cancel_reason, 'insufficient_funds', 'with the reason');
SELECT is(tests.bal('kai'), 5000::bigint, 'nothing posted; Cash is untouched');
SELECT tests.act_as('u_kai');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'order_canceled'), 1, 'the kid is told');

-- try_fill twice fills once ------------------------------------------------------------------------
SELECT tests.tick('M5', 100, now() - interval '1 second');
SELECT tests.act_as('u_kim');
SELECT tests.place('m5', 'fam', 'M5', 'buy', 'market', 500, NULL);
SELECT tests.as_service(format('SELECT service.try_fill_order(%L)', (tests.ord('m5')).id));
SELECT tests.as_service(format('SELECT service.try_fill_order(%L)', (tests.ord('m5')).id));
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM transactions WHERE metadata ->> 'order_id' = (tests.ord('m5')).id::text), 1,
  'try_fill twice fills once');

-- A canceled order never fills -----------------------------------------------------------------------
SELECT tests.tick('C1', 100, now() - interval '1 second');
SELECT tests.act_as('u_kim');
SELECT tests.place('c1', 'fam', 'C1', 'buy', 'limit', NULL, '1', '99');
SELECT tests.ok(api.cancel_order(tests.fam('fam'), (tests.ord('c1')).id));
SELECT tests.tick('C1', 98, now() + interval '1 second');
SELECT is((tests.ord('c1')).status::text, 'canceled', 'canceled order never fills');
SELECT is((tests.ord('c1')).transaction_id, NULL, 'and posted nothing');

-- Notifications and the ledger ------------------------------------------------------------------------
SELECT is((SELECT body FROM notifications WHERE kind = 'order_filled' AND data ->> 'order_id' = (tests.ord('m1')).id::text),
  'Bought $5.00 of M1 at $100.00', 'the kid is told what filled');
SELECT tests.act_as('u_pat');
SELECT ok((SELECT count(*) FROM notifications WHERE kind = 'kid_order_filled') > 0, 'parents hear about trades');
SELECT tests.act_as_admin();
SELECT is((SELECT sum(amount_cents)::bigint FROM entries WHERE family_id = tests.fam('fam')), 0::bigint, 'ledger balanced');
SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'cached balances match entries');
SELECT is(tests.bal('kim', 'investing'),
  (SELECT sum(cost_basis_cents)::bigint FROM positions WHERE membership_id = tests.id('kim')), 'Investing = cost basis of longs');

SELECT * FROM finish();
ROLLBACK;
