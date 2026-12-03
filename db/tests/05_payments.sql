-- Pay, charge, requests, savings, freeze and daily limit, idempotency.
BEGIN;
SELECT plan(56);
SELECT tests.standard_family();

-- Parent sends money (from the treasury) ------------------------------------------
SELECT tests.act_as('u_pat');
SELECT is(api.pay(tests.fam('fam'), tests.id('kim'), 5000, 'starter', '0000', 'key-wrongpin1') ->> 'error', 'wrong_pin',
  'wrong PIN refuses the payment');
SELECT is(tests.bal('kim'), 0::bigint, 'no money moved on a wrong PIN');

SELECT tests.put('p1', tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 5000, 'starter', '1111', 'key-parent-send-1')));
SELECT is(tests.bal('kim'), 5000::bigint, 'kid received $50');
SELECT is(tests.treasury('fam'), -5000::bigint, 'treasury printed $50');
SELECT is((SELECT kind::text FROM transactions WHERE id = tests.id('p1', 'transaction_id')), 'parent_send', 'recorded as a parent send');

-- Idempotency: a double-tap replays, never pays twice.
SELECT is(api.pay(tests.fam('fam'), tests.id('kim'), 5000, 'starter', '1111', 'key-parent-send-1'), tests.get('p1'),
  'same key replays the first result');
SELECT is(tests.bal('kim'), 5000::bigint, 'replay did not pay twice');
SELECT is((SELECT count(*)::int FROM transactions WHERE family_id = tests.fam('fam')), 1, 'still one transaction');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kim'), 9000, 'starter', '1111', 'key-parent-send-1') $$,
  'P0001', 'idempotency_key_reused', 'same key with a different amount is refused');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kim'), 100, NULL, '1111', NULL) $$,
  'P0001', 'idempotency_key_required', 'every money request needs a key');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('sam'), 100, NULL, '1111', tests.key()) $$,
  'P0001', 'invalid_recipient', 'parents share the treasury, so they cannot pay each other');

-- Kid pays sibling --------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 1500, 'pizza 🍕', '1234', 'key-kim-kai-1'));
SELECT is(tests.bal('kim'), 3500::bigint, 'sender down $15');
SELECT is(tests.bal('kai'), 1500::bigint, 'sibling up $15 instantly');
SELECT is((SELECT memo FROM transactions WHERE kind = 'payment'), 'pizza 🍕', 'note (with emoji) is kept');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), 999999, NULL, '1234', tests.key()) $$,
  'P0001', 'insufficient_funds', 'cannot send more than you have');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kim'), 100, NULL, '1234', tests.key()) $$,
  'P0001', 'cannot_pay_self', 'cannot pay yourself');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), 0, NULL, '1234', tests.key()) $$,
  'P0001', 'invalid_amount', 'zero is not an amount');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), -500, NULL, '1234', tests.key()) $$,
  'P0001', 'invalid_amount', 'negative amounts cannot pull money');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), 100, repeat('x', 141), '1234', tests.key()) $$,
  'P0001', 'memo_too_long', 'notes are capped at 140 characters');

-- Kid pays a parent: money returns to the treasury.
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('pat'), 500, 'chores loan', '1234', tests.key()));
SELECT is(tests.treasury('fam'), -4500::bigint, 'paying a parent returns money to the treasury');
SELECT tests.act_as('u_pat');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'payment_received'), 1, 'the parent was told they got paid');
SELECT tests.act_as('u_kai');
SELECT is((SELECT body FROM notifications WHERE kind = 'payment_received'), 'Kim paid you $15.00: pizza 🍕', 'recipient was notified');

-- Parent charges a kid ----------------------------------------------------------------
SELECT throws_ok($$ SELECT api.charge(tests.fam('fam'), tests.id('kim'), 100, NULL, '1234', tests.key()) $$,
  'P0001', 'parent_only', 'kids cannot charge');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.charge(tests.fam('fam'), tests.id('kai'), 500, 'broke a glass', '1111', tests.key()));
SELECT is(tests.bal('kai'), 1000::bigint, 'charge took $5 from the kid');
SELECT throws_ok($$ SELECT api.charge(tests.fam('fam'), tests.id('kai'), 5000, NULL, '1111', tests.key()) $$,
  'P0001', 'insufficient_funds', 'a charge cannot push a kid below zero');
SELECT is(api.charge(tests.fam('fam'), tests.id('kai'), 100, NULL, '9999', tests.key()) ->> 'error', 'wrong_pin',
  'charging needs the parent''s PIN');

-- Freeze ----------------------------------------------------------------------------------
SELECT tests.ok(api.set_frozen(tests.fam('fam'), tests.id('kim'), true));
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), 100, NULL, '1234', tests.key()) $$,
  'P0001', 'wallet_frozen', 'a frozen wallet cannot send');
SELECT tests.ok(api.move_to_savings(tests.fam('fam'), 1000, tests.key()));
SELECT is(tests.bal('kim', 'savings'), 1000::bigint, 'a frozen wallet can still move money into Savings');
SELECT throws_ok($$ SELECT api.move_from_savings(tests.fam('fam'), 100, '1234', tests.key()) $$,
  'P0001', 'wallet_frozen', 'a frozen wallet cannot take money out of Savings');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 100, NULL, '1111', tests.key()));
SELECT is(tests.bal('kim'), 2100::bigint, 'a frozen wallet can still receive');
SELECT tests.ok(api.set_frozen(tests.fam('fam'), tests.id('kim'), false));

-- Daily send limit (Kim has sent $15 + $5 = $20 today) -------------------------------------------
SELECT tests.ok(api.set_send_limit(tests.fam('fam'), tests.id('kim'), 2000));
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), 1, NULL, '1234', tests.key()) $$,
  'P0001', 'daily_limit_exceeded', 'limit counts what was already sent today');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.set_send_limit(tests.fam('fam'), tests.id('kim'), 2500));
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 500, NULL, '1234', tests.key()));
SELECT throws_ok($$ SELECT api.pay(tests.fam('fam'), tests.id('kai'), 1, NULL, '1234', tests.key()) $$,
  'P0001', 'daily_limit_exceeded', 'limit is exact to the cent');
SELECT tests.ok(api.move_to_savings(tests.fam('fam'), 100, tests.key()));
SELECT pass('moving to Savings does not count against the limit');
-- Yesterday's sends don't count.
SELECT tests.act_as_admin();
SET LOCAL session_replication_role = replica; -- test-only: bypass the immutability trigger
UPDATE entries SET created_at = created_at - interval '1 day' WHERE account_id = internal.account_id(tests.id('kim'), 'cash');
SET LOCAL session_replication_role = origin;
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kai'), 1500, NULL, '1234', tests.key()));
SELECT pass('the limit resets each day (in the family''s time zone)');
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.set_send_limit(tests.fam('fam'), tests.id('kim'), NULL));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 5000, 'top up', '1111', tests.key()));

-- Requests ----------------------------------------------------------------------------------
SELECT tests.act_as('u_kai');
SELECT tests.put('r1', tests.ok(api.request_money(tests.fam('fam'), tests.id('kim'), 300, 'movie', tests.key())));
SELECT throws_ok($$ SELECT api.request_money(tests.fam('fam'), tests.id('kai'), 300, NULL, tests.key()) $$,
  'P0001', 'cannot_pay_self', 'cannot request from yourself');
SELECT throws_ok($$ SELECT api.respond_request(tests.fam('fam'), tests.id('r1', 'request_id'), true, '1234', tests.key()) $$,
  'P0001', 'not_payer', 'only the payer can respond');
SELECT tests.act_as('u_kim');
SELECT is((SELECT body FROM notifications WHERE kind = 'money_requested'), 'Kai requested $3.00: movie', 'payer was notified');
SELECT tests.ok(api.respond_request(tests.fam('fam'), tests.id('r1', 'request_id'), false, NULL, tests.key()));
SELECT is((SELECT status::text FROM money_requests WHERE id = tests.id('r1', 'request_id')), 'declined', 'request declined');

SELECT tests.act_as('u_kai');
SELECT tests.put('r2', tests.ok(api.request_money(tests.fam('fam'), tests.id('kim'), 300, 'movie', tests.key())));
SELECT tests.act_as('u_kim');
SELECT is(api.respond_request(tests.fam('fam'), tests.id('r2', 'request_id'), true, '0000', tests.key()) ->> 'error', 'wrong_pin',
  'accepting a request needs the PIN');
SELECT is((SELECT status::text FROM money_requests WHERE id = tests.id('r2', 'request_id')), 'pending', 'still pending after a wrong PIN');
SELECT tests.put('kai_before', to_jsonb(tests.bal('kai')));
SELECT tests.put('acc', tests.ok(api.respond_request(tests.fam('fam'), tests.id('r2', 'request_id'), true, '1234', 'key-accept-r2')));
SELECT is(tests.bal('kai'), (tests.get('kai_before'))::bigint + 300, 'accepting pays the requester');
SELECT is(api.respond_request(tests.fam('fam'), tests.id('r2', 'request_id'), true, '1234', 'key-accept-r2'), tests.get('acc'),
  'double-tapping accept replays instead of paying twice');
SELECT throws_ok($$ SELECT api.respond_request(tests.fam('fam'), tests.id('r2', 'request_id'), true, '1234', tests.key()) $$,
  'P0001', 'request_not_pending', 'a paid request cannot be paid again');

-- Kid asks a parent; parent pays from the treasury.
SELECT tests.put('r3', tests.ok(api.request_money(tests.fam('fam'), tests.id('sam'), 700, 'bus fare', tests.key())));
SELECT tests.act_as('u_sam');
SELECT tests.put('t_before', to_jsonb(tests.treasury('fam')));
SELECT tests.ok(api.respond_request(tests.fam('fam'), tests.id('r3', 'request_id'), true, '2222', tests.key()));
SELECT is(tests.treasury('fam'), (tests.get('t_before'))::bigint - 700, 'parent paid the request from the treasury');

-- Cancel.
SELECT tests.act_as('u_kim');
SELECT tests.put('r4', tests.ok(api.request_money(tests.fam('fam'), tests.id('kai'), 100, NULL, tests.key())));
SELECT tests.act_as('u_kai');
SELECT throws_ok($$ SELECT api.cancel_request(tests.fam('fam'), tests.id('r4', 'request_id')) $$,
  'P0001', 'not_requester', 'only the requester can cancel');
SELECT tests.act_as('u_kim');
SELECT tests.ok(api.cancel_request(tests.fam('fam'), tests.id('r4', 'request_id')));
SELECT is((SELECT status::text FROM money_requests WHERE id = tests.id('r4', 'request_id')), 'canceled', 'request canceled');

-- Request visibility: Kai can't see Kim's request to Sam.
SELECT tests.act_as('u_kai');
SELECT is((SELECT count(*)::int FROM money_requests WHERE id = tests.id('r3', 'request_id')), 0,
  'siblings cannot see each other''s requests with others');
SELECT tests.act_as('u_pat');
SELECT is((SELECT count(*)::int FROM money_requests), 4, 'parents see every request in the family');

-- Savings ------------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT is(api.move_from_savings(tests.fam('fam'), 100, '0000', tests.key()) ->> 'error', 'wrong_pin',
  'taking money out of Savings needs the PIN');
SELECT tests.ok(api.move_from_savings(tests.fam('fam'), 400, '1234', tests.key()));
SELECT is(tests.bal('kim', 'savings'), 700::bigint, 'Savings down $4');
SELECT throws_ok($$ SELECT api.move_from_savings(tests.fam('fam'), 701, '1234', tests.key()) $$,
  'P0001', 'insufficient_funds', 'cannot take out more than is saved');
SELECT throws_ok($$ SELECT api.move_to_savings(tests.fam('fam'), 999999, tests.key()) $$,
  'P0001', 'insufficient_funds', 'cannot save more cash than you have');
SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.move_to_savings(tests.fam('fam'), 100, tests.key()) $$,
  'P0001', 'kids_only', 'parents have no Savings');

-- Visibility and invariants ----------------------------------------------------------------
SELECT tests.act_as('u_kai');
SELECT is((SELECT count(*)::int FROM accounts), 2, 'Kai sees only his own accounts');
SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'cached balances match the ledger');
SELECT is((SELECT sum(balance_cents)::bigint FROM accounts WHERE family_id = tests.fam('fam')), 0::bigint,
  'the family''s accounts sum to zero');

SELECT * FROM finish();
ROLLBACK;
