-- Ledger: double entry, balances, overdraft rules, immutability, visibility.
BEGIN;
SELECT plan(36);

-- Fixture: family F (parent P, kids K1, K2) and family G (parent Q) ----------
INSERT INTO users (id) VALUES ('u_p'), ('u_k1'), ('u_k2'), ('u_q');
INSERT INTO families (id, name) VALUES
  ('00000000-0000-0000-0000-00000000000f', 'F'),
  ('00000000-0000-0000-0000-00000000000e', 'G');
INSERT INTO memberships (id, family_id, user_id, role, handle, display_name) VALUES
  ('00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-00000000000f', 'u_p',  'parent', 'pat', 'Pat'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000f', 'u_k1', 'kid',    'kim', 'Kim'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-00000000000f', 'u_k2', 'kid',    'kai', 'Kai'),
  ('00000000-0000-0000-0000-0000000000b0', '00000000-0000-0000-0000-00000000000e', 'u_q',  'parent', 'quinn', 'Quinn');
SELECT internal.create_treasury('00000000-0000-0000-0000-00000000000f');
SELECT internal.create_treasury('00000000-0000-0000-0000-00000000000e');
SELECT internal.create_member_accounts(m) FROM memberships m;

CREATE TEMP TABLE ids AS SELECT
  internal.treasury_id('00000000-0000-0000-0000-00000000000f') AS t,
  internal.treasury_id('00000000-0000-0000-0000-00000000000e') AS tg,
  internal.account_id('00000000-0000-0000-0000-0000000000a1', 'cash') AS k1,
  internal.account_id('00000000-0000-0000-0000-0000000000a1', 'savings') AS k1s,
  internal.account_id('00000000-0000-0000-0000-0000000000a2', 'cash') AS k2;
GRANT SELECT ON ids TO kinomy_user;

-- Structure -----------------------------------------------------------------
SELECT col_type_is('public', 'accounts', 'balance_cents', 'bigint', 'balances are integer cents');
SELECT col_type_is('public', 'entries', 'amount_cents', 'bigint', 'entries are integer cents');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = '00000000-0000-0000-0000-0000000000a1'), 2, 'kids get cash and savings');
SELECT is((SELECT count(*)::int FROM accounts WHERE membership_id = '00000000-0000-0000-0000-0000000000a0'), 0, 'parents pay from the treasury, no personal accounts');
SELECT is((SELECT allow_negative FROM accounts WHERE id = (SELECT t FROM ids)), true, 'treasury may go negative');
SELECT throws_ok($$ SELECT internal.create_treasury('00000000-0000-0000-0000-00000000000f') $$, '23505', NULL, 'one treasury per family');

-- Posting -------------------------------------------------------------------
SELECT lives_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'parent_send',
    '00000000-0000-0000-0000-0000000000a0', 'starter', ARRAY[(SELECT t FROM ids), (SELECT k1 FROM ids)], ARRAY[-1000, 1000]::bigint[])
$$, 'treasury pays a kid');
SELECT is((SELECT balance_cents FROM accounts WHERE id = (SELECT k1 FROM ids)), 1000::bigint, 'kid balance went up');
SELECT is((SELECT balance_cents FROM accounts WHERE id = (SELECT t FROM ids)), -1000::bigint, 'treasury went negative (money printed)');

SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    '00000000-0000-0000-0000-0000000000a1', NULL, ARRAY[(SELECT k1 FROM ids), (SELECT k2 FROM ids)], ARRAY[-500, 400]::bigint[])
$$, 'P0001', 'unbalanced', 'entries must sum to zero');
SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    NULL, NULL, ARRAY[(SELECT k1 FROM ids)], ARRAY[0]::bigint[])
$$, 'P0001', 'invalid_entries', 'needs at least two non-zero legs');
SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    NULL, NULL, ARRAY[(SELECT k1 FROM ids), (SELECT k2 FROM ids)], ARRAY[0, 0]::bigint[])
$$, 'P0001', 'invalid_entries', 'zero legs are rejected');
SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    NULL, NULL, ARRAY[(SELECT k1 FROM ids), (SELECT k2 FROM ids)], ARRAY[-1001, 1001]::bigint[])
$$, 'P0001', 'insufficient_funds', 'kids can never go below zero');
SELECT is((SELECT balance_cents FROM accounts WHERE id = (SELECT k1 FROM ids)), 1000::bigint, 'failed post leaves balance unchanged');
SELECT lives_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    '00000000-0000-0000-0000-0000000000a1', 'all of it', ARRAY[(SELECT k1 FROM ids), (SELECT k2 FROM ids)], ARRAY[-1000, 1000]::bigint[])
$$, 'spending to exactly zero is fine');
SELECT is((SELECT balance_cents FROM accounts WHERE id = (SELECT k1 FROM ids)), 0::bigint, 'kid at zero');
SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    NULL, NULL, ARRAY[(SELECT tg FROM ids), (SELECT k2 FROM ids)], ARRAY[-100, 100]::bigint[])
$$, 'P0001', 'account_family_mismatch', 'cannot move money across families');
SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'payment',
    NULL, NULL, ARRAY[(SELECT k2 FROM ids), (SELECT k2 FROM ids)], ARRAY[-100, 100]::bigint[])
$$, 'P0001', 'invalid_entries', 'an account appears once per transaction');

-- Closed accounts -------------------------------------------------------------
UPDATE accounts SET closed_at = now() WHERE id = (SELECT k1s FROM ids);
SELECT throws_ok($$
  SELECT internal.post_transaction('00000000-0000-0000-0000-00000000000f', 'parent_send',
    NULL, NULL, ARRAY[(SELECT t FROM ids), (SELECT k1s FROM ids)], ARRAY[-100, 100]::bigint[])
$$, 'P0001', 'account_closed', 'closed accounts take no postings');
UPDATE accounts SET closed_at = NULL WHERE id = (SELECT k1s FROM ids);

-- Immutability and invariants ------------------------------------------------------
SELECT throws_ok($$ UPDATE entries SET amount_cents = amount_cents * 2 $$, 'P0001', 'ledger_immutable', 'entries cannot be edited');
SELECT throws_ok($$ DELETE FROM entries $$, 'P0001', 'ledger_immutable', 'entries cannot be deleted');
SELECT throws_ok($$ UPDATE transactions SET memo = 'x' $$, 'P0001', 'ledger_immutable', 'transactions cannot be edited');
SELECT throws_ok($$ DELETE FROM transactions $$, 'P0001', 'ledger_immutable', 'transactions cannot be deleted');
SELECT throws_ok($$ UPDATE accounts SET balance_cents = 99999 WHERE id = (SELECT k2 FROM ids) $$,
  'P0001', 'balance_is_derived', 'cached balances cannot be edited directly');

-- An unbalanced write that bypasses post_transaction is caught at commit.
SAVEPOINT raw;
INSERT INTO transactions (id, family_id, kind) VALUES ('00000000-0000-0000-0000-0000000000dd', '00000000-0000-0000-0000-00000000000f', 'payment');
INSERT INTO entries (transaction_id, account_id, amount_cents) VALUES ('00000000-0000-0000-0000-0000000000dd', (SELECT k2 FROM ids), 5);
SELECT throws_ok($$ SET CONSTRAINTS ALL IMMEDIATE $$, 'P0001', 'unbalanced', 'deferred check catches raw unbalanced entries');
ROLLBACK TO SAVEPOINT raw;

SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'every cached balance equals the sum of its entries');
SELECT is((SELECT sum(balance_cents) FROM accounts WHERE family_id = '00000000-0000-0000-0000-00000000000f'), 0::numeric, 'a family''s accounts always sum to zero');

-- Visibility (RLS) ------------------------------------------------------------
SELECT tests.act_as('u_k1');
SELECT is((SELECT count(*)::int FROM accounts), 2, 'a kid sees only their own accounts');
SELECT is((SELECT count(*)::int FROM transactions), 2, 'a kid sees transactions they are part of');
SELECT is((SELECT count(*)::int FROM entries), 2, 'a kid sees only entries on their own accounts');
SELECT throws_ok($$ INSERT INTO transactions (family_id, kind) VALUES ('00000000-0000-0000-0000-00000000000f', 'payment') $$,
  '42501', NULL, 'clients cannot insert transactions');
SELECT throws_ok($$ UPDATE accounts SET balance_cents = 1000000 $$, '42501', NULL, 'clients cannot update balances');

SELECT tests.act_as('u_p');
SELECT is((SELECT count(*)::int FROM accounts), 5, 'a parent sees every account in the family, including the treasury');
SELECT is((SELECT count(*)::int FROM transactions), 2, 'a parent sees all family transactions');

SELECT tests.act_as('u_q');
SELECT is((SELECT count(*)::int FROM accounts WHERE family_id = '00000000-0000-0000-0000-00000000000f'), 0, 'another family''s parent sees no accounts');
SELECT is((SELECT count(*)::int FROM transactions), 0, 'another family''s parent sees no transactions');
SELECT tests.act_as_admin();

SELECT * FROM finish();
ROLLBACK;
