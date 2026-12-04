-- Trading reads: search, portfolio, leaderboard, home, drawings, market service helpers.
BEGIN;
SELECT plan(21);
SELECT tests.standard_family();
UPDATE memberships SET investing_cap_pct = 100 WHERE id IN (tests.id('kim'), tests.id('kai'));
SELECT tests.instrument(s) FROM unnest(ARRAY['AAPL','APLE','PV','LB1','LB2']) s;
SELECT tests.instrument('BTC-USD', 'crypto');
UPDATE instruments SET name = 'Apple Inc' WHERE symbol = 'AAPL';
UPDATE instruments SET name = 'Hospitality Trust' WHERE symbol = 'APLE';
UPDATE instruments SET name = 'Bitcoin' WHERE symbol = 'BTC-USD';
SELECT tests.tick(s, 100, now() - interval '1 second') FROM unnest(ARRAY['AAPL','APLE','PV','LB1','LB2','BTC-USD']) s;
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 100000, NULL, '1111', tests.key()));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 100000, NULL, '1111', tests.key()));

-- Search ----------------------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT is(jsonb_array_length(tests.ok(api.market_search(tests.fam('fam'), 'ap')) -> 'results'), 0,
  'search hides stocks when the family flag is off');
SELECT is(tests.ok(api.market_search(tests.fam('fam'), 'bit')) -> 'results' -> 0 ->> 'symbol', 'BTC-USD',
  'crypto is always searchable, by name too');
SELECT throws_ok($$ SELECT api.instrument(tests.fam('fam'), 'AAPL') $$, 'P0001', 'stocks_disabled',
  'stock detail is hidden too');
SELECT tests.act_as_admin();
UPDATE families SET stocks_enabled = true WHERE id = tests.fam('fam');
SELECT tests.act_as('u_kim');
SELECT is((SELECT array_agg(r ->> 'symbol') FROM jsonb_array_elements(tests.ok(api.market_search(tests.fam('fam'), 'ap')) -> 'results') r),
  ARRAY['APLE', 'AAPL'], 'search finds by symbol prefix, then name');

-- Portfolio -------------------------------------------------------------------------------------
SELECT tests.place('pv', 'fam', 'PV', 'buy', 'market', NULL, '1');
SELECT tests.tick('PV', 110, now() + interval '1 second');
SELECT tests.act_as_admin();
UPDATE quotes SET prev_close = 105 WHERE instrument_id = (SELECT id FROM instruments WHERE symbol = 'PV');
SELECT tests.act_as('u_kim');
SELECT is((tests.ok(api.portfolio(tests.fam('fam'))) ->> 'value_cents')::bigint, 11000::bigint,
  'portfolio values long at last price');
SELECT is((tests.ok(api.portfolio(tests.fam('fam'))) ->> 'day_change_cents')::bigint, 500::bigint,
  'day change vs previous close');
SELECT is(api.portfolio(tests.fam('fam')) -> 'positions' -> 0 ->> 'gain_cents', '1000', 'gain on the position');
SELECT tests.place('pv_lim', 'fam', 'PV', 'buy', 'limit', NULL, '1', '50');
SELECT is((api.portfolio(tests.fam('fam')) ->> 'buying_power_cents')::bigint, tests.bal('kim') - 5000,
  'buying power excludes reservations');
SELECT is(jsonb_array_length(tests.ok(api.orders(tests.fam('fam'), NULL, 'open', NULL, NULL)) -> 'orders'), 1,
  'open orders list');
SELECT throws_ok($$ SELECT api.kid_portfolio(tests.fam('fam'), tests.id('kai')) $$, 'P0001', 'parent_only',
  'a kid cannot see a sibling''s portfolio');
SELECT tests.act_as('u_pat');
SELECT is((tests.ok(api.kid_portfolio(tests.fam('fam'), tests.id('kim'))) ->> 'value_cents')::bigint, 11000::bigint,
  'parent sees the kid portfolio');

-- Leaderboard: time-weighted, so investing more doesn't rank higher --------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.place('lb1', 'fam', 'LB1', 'buy', 'market', 1000, NULL);
SELECT tests.act_as('u_kai');
SELECT tests.place('lb2', 'fam', 'LB2', 'buy', 'market', 10000, NULL);
SELECT tests.tick('LB1', 110, now() + interval '1 second');
SELECT tests.tick('LB2', 105, now() + interval '1 second');
SELECT tests.as_service($$ SELECT service.record_snapshots('daily', now()) $$);
SELECT is((SELECT array_agg(e ->> 'return_bps') FROM jsonb_array_elements(tests.ok(api.leaderboard(tests.fam('fam'), 'all')) -> 'entries') e),
  ARRAY['1000', '500'], 'leaderboard is time-weighted: Kim +10% beats Kai +5%');
SELECT is(tests.ok(api.leaderboard(tests.fam('fam'), 'all')) -> 'entries' -> 0 ->> 'display_name', 'Kim', 'Kim first');

-- Home --------------------------------------------------------------------------------------------------
SELECT is((tests.ok(api.home(tests.fam('fam'))) -> 'investing' ->> 'value_cents')::bigint, 10500::bigint, 'home has investing for kids');
SELECT tests.act_as('u_pat');
SELECT is(api.home(tests.fam('fam')) -> 'investing', 'null'::jsonb, 'not for parents');

-- Drawings ------------------------------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.save_drawings('PV', '[{"id": "a", "type": "trend"}]'));
SELECT is(jsonb_array_length(api.drawings('PV') -> 'drawings'), 1, 'drawings are saved');
SELECT tests.act_as('u_kai');
SELECT is(jsonb_array_length(api.drawings('PV') -> 'drawings'), 0, 'drawings are per user');
SELECT throws_ok($$ SELECT api.save_drawings('PV', jsonb_build_array(repeat('x', 70000))) $$, 'P0001', 'invalid_input',
  'drawings are size-capped');

-- Market service: stream slots ------------------------------------------------------------------------------
SELECT tests.standard_family('b_');
SELECT tests.act_as_admin();
INSERT INTO watchlists (membership_id, instrument_id, sort_order)
SELECT tests.id('b_kim'), id, 1 FROM instruments WHERE symbol IN ('AAPL', 'BTC-USD');
SELECT is((SELECT priority FROM service.stream_wanted() WHERE symbol = 'PV'), 1, 'open orders come first');
SELECT is((SELECT priority FROM service.stream_wanted() WHERE symbol = 'BTC-USD'), 4, 'watched crypto streams');
SELECT is((SELECT count(*)::int FROM service.stream_wanted() WHERE symbol = 'AAPL'), 0,
  'stocks watched in a family without stocks do not');

SELECT * FROM finish();
ROLLBACK;
