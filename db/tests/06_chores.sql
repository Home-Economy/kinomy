-- Chores: create, claim, submit, send back, approve (auto-pay), repeat, expire.
BEGIN;
SELECT plan(40);
SELECT tests.standard_family();

-- Creating ------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.create_chore(tests.fam('fam'), 'Trash', 300, 'once', NULL, NULL, NULL, NULL) $$,
  'P0001', 'parent_only', 'kids cannot create chores');

SELECT tests.act_as('u_pat');
SELECT throws_ok($$ SELECT api.create_chore(tests.fam('fam'), 'Trash', 0, 'once', NULL, NULL, NULL, NULL) $$,
  'P0001', 'invalid_amount', 'chores pay something');
SELECT throws_ok($$ SELECT api.create_chore(tests.fam('fam'), 'Trash', 300, 'weekly', '{}', NULL, NULL, NULL) $$,
  'P0001', 'invalid_schedule', 'weekly chores need days');
SELECT throws_ok($$ SELECT api.create_chore(tests.fam('fam'), 'Trash', 300, 'once', NULL, tests.id('sam'), NULL, NULL) $$,
  'P0001', 'kids_only', 'chores are assigned to kids');

SELECT tests.put('trash', tests.ok(api.create_chore(tests.fam('fam'), 'Take out trash', 300, 'once', NULL, tests.id('kim'), NULL, NULL)));
SELECT tests.put('trash_o', (SELECT to_jsonb(o) FROM chore_occurrences o WHERE chore_id = tests.id('trash', 'chore_id')));
SELECT is((SELECT (status::text, assignee_id) FROM chore_occurrences WHERE id = tests.id('trash_o', 'id')),
  ('open'::text, tests.id('kim')), 'an assigned one-time chore is ready for its kid');

-- Visibility.
SELECT tests.act_as('u_kai');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE id = tests.id('trash_o', 'id')), 0,
  'siblings do not see each other''s assigned chores');
SELECT throws_ok($$ SELECT api.submit_chore(tests.fam('fam'), tests.id('trash_o', 'id'), NULL, NULL) $$,
  'P0001', 'not_your_chore', 'cannot submit someone else''s chore');

-- Submit, send back, resubmit, approve ---------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE id = tests.id('trash_o', 'id')), 1, 'the kid sees their chore');
SELECT throws_ok($$ SELECT api.submit_chore(tests.fam('fam'), tests.id('trash_o', 'id'), 'chores/someone-else/x.jpg', NULL) $$,
  'P0001', 'invalid_photo_path', 'photos must live under this family''s chore folder');
SELECT tests.ok(api.submit_chore(tests.fam('fam'), tests.id('trash_o', 'id'),
  format('chores/%s/%s/photo.jpg', tests.fam('fam'), tests.id('trash_o', 'id')), 'done!'));
SELECT is((SELECT status::text FROM chore_occurrences WHERE id = tests.id('trash_o', 'id')), 'submitted', 'marked done');
SELECT throws_ok($$ SELECT api.approve_chore(tests.fam('fam'), tests.id('trash_o', 'id'), '1234', tests.key()) $$,
  'P0001', 'parent_only', 'kids cannot approve');

SELECT tests.act_as('u_sam');
SELECT is((SELECT count(*)::int FROM notifications WHERE kind = 'chore_submitted'), 1, 'parents are told a chore is ready to review');
SELECT tests.ok(api.send_back_chore(tests.fam('fam'), tests.id('trash_o', 'id'), 'Recycling too, please'));
SELECT is((SELECT (status::text, review_note) FROM chore_occurrences WHERE id = tests.id('trash_o', 'id')),
  ('sent_back'::text, 'Recycling too, please'::text), 'sent back with a note');
SELECT throws_ok($$ SELECT api.approve_chore(tests.fam('fam'), tests.id('trash_o', 'id'), '2222', tests.key()) $$,
  'P0001', 'chore_not_submitted', 'only submitted chores can be approved');

SELECT tests.act_as('u_kim');
SELECT is((SELECT body FROM notifications WHERE kind = 'chore_sent_back'), 'Take out trash: Recycling too, please',
  'the kid is told why');
SELECT tests.ok(api.submit_chore(tests.fam('fam'), tests.id('trash_o', 'id'), NULL, 'recycling done'));

SELECT tests.act_as('u_pat');
SELECT is(api.approve_chore(tests.fam('fam'), tests.id('trash_o', 'id'), '0000', tests.key()) ->> 'error', 'wrong_pin',
  'approving (which pays) needs the parent''s PIN');
SELECT tests.put('appr', tests.ok(api.approve_chore(tests.fam('fam'), tests.id('trash_o', 'id'), '1111', 'key-approve-trash')));
SELECT is(tests.bal('kim'), 300::bigint, 'approval paid the kid');
SELECT is(tests.treasury('fam'), -300::bigint, 'from the treasury');
SELECT is((SELECT kind::text FROM transactions WHERE id = tests.id('appr', 'transaction_id')), 'chore_payout', 'recorded as a chore payout');
SELECT is(api.approve_chore(tests.fam('fam'), tests.id('trash_o', 'id'), '1111', 'key-approve-trash'), tests.get('appr'),
  'double-tap approve replays');
SELECT throws_ok($$ SELECT api.approve_chore(tests.fam('fam'), tests.id('trash_o', 'id'), '1111', tests.key()) $$,
  'P0001', 'chore_not_submitted', 'cannot pay a chore twice');
SELECT is(tests.bal('kim'), 300::bigint, 'paid once');
SELECT tests.act_as('u_kim');
SELECT is((SELECT body FROM notifications WHERE kind = 'chore_approved'), 'Take out trash +$3.00', 'the kid is told they got paid');

-- Open chores: first to claim gets it --------------------------------------------------------
SELECT tests.act_as('u_pat');
SELECT tests.put('dishes', tests.ok(api.create_chore(tests.fam('fam'), 'Dishes', 100, 'daily', NULL, NULL, NULL, NULL)));
SELECT tests.put('dishes_o', (SELECT to_jsonb(o) FROM chore_occurrences o WHERE chore_id = tests.id('dishes', 'chore_id')));
SELECT tests.act_as('u_kai');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE id = tests.id('dishes_o', 'id')), 1, 'everyone sees open chores');
SELECT throws_ok($$ SELECT api.submit_chore(tests.fam('fam'), tests.id('dishes_o', 'id'), NULL, NULL) $$,
  'P0001', 'not_your_chore', 'open chores must be claimed first');
SELECT tests.ok(api.claim_chore(tests.fam('fam'), tests.id('dishes_o', 'id')));
SELECT tests.act_as('u_kim');
SELECT throws_ok($$ SELECT api.claim_chore(tests.fam('fam'), tests.id('dishes_o', 'id')) $$,
  'P0001', 'already_claimed', 'second claimer loses');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE id = tests.id('dishes_o', 'id')), 0,
  'once claimed, it is no longer visible to siblings');

-- Repetition (family time zone: America/Chicago) -------------------------------------------------
SELECT tests.act_as_admin();
SELECT is(internal.generate_chore_occurrences(now()), 0, 'today''s occurrences already exist; generating again adds none');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE chore_id = tests.id('dishes', 'chore_id')), 1, 'one per day');
SELECT internal.generate_chore_occurrences(now() + interval '1 day');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE chore_id = tests.id('dishes', 'chore_id')), 2, 'a daily chore repeats the next day');

SELECT tests.act_as('u_pat');
-- Weekly on tomorrow's weekday only.
SELECT tests.put('mow', tests.ok(api.create_chore(tests.fam('fam'), 'Mow', 500, 'weekly',
  ARRAY[((extract(dow FROM now() AT TIME ZONE 'America/Chicago')::int + 1) % 7)]::smallint[], tests.id('kai'), NULL, NULL)));
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE chore_id = tests.id('mow', 'chore_id')), 0, 'not due on other weekdays');
SELECT tests.act_as_admin();
SELECT internal.generate_chore_occurrences(now() + interval '1 day');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE chore_id = tests.id('mow', 'chore_id')), 1, 'appears on its weekday');

-- Archiving ---------------------------------------------------------------------------------
SELECT tests.act_as('u_pat');
SELECT tests.ok(api.archive_chore(tests.fam('fam'), tests.id('mow', 'chore_id')));
SELECT tests.act_as_admin();
SELECT is((SELECT status::text FROM chore_occurrences WHERE chore_id = tests.id('mow', 'chore_id')), 'canceled',
  'archiving cancels pending occurrences');
SELECT internal.generate_chore_occurrences(now() + interval '8 days');
SELECT is((SELECT count(*)::int FROM chore_occurrences WHERE chore_id = tests.id('mow', 'chore_id')), 1, 'archived chores stop repeating');

-- Expiry -----------------------------------------------------------------------------------
SELECT tests.act_as('u_pat');
SELECT tests.put('bed', tests.ok(api.create_chore(tests.fam('fam'), 'Make bed', 50, 'once', NULL, tests.id('kim'), NULL, NULL)));
SELECT tests.act_as_admin();
SELECT internal.expire_chores(now() + interval '3 days');
SELECT is((SELECT status::text FROM chore_occurrences WHERE chore_id = tests.id('dishes', 'chore_id') ORDER BY for_date LIMIT 1),
  'expired', 'missed chores expire after their day ends');
SELECT is((SELECT status::text FROM chore_occurrences WHERE chore_id = tests.id('bed', 'chore_id')), 'open',
  'one-time chores without a due date never expire');
SELECT is((SELECT count(*)::int FROM transactions WHERE kind = 'chore_payout'), 1, 'expiry has no penalty or payment');

-- Another family can't touch these chores -----------------------------------------------------
SELECT tests.standard_family('x_');
SELECT tests.act_as('x_u_pat');
SELECT is((SELECT count(*)::int FROM chores WHERE family_id = tests.fam('fam')), 0, 'other families see none of our chores');
SELECT throws_ok($$ SELECT api.send_back_chore(tests.fam('x_fam'), tests.id('trash_o', 'id'), 'no') $$,
  'P0001', 'chore_not_found', 'cannot reach our chores through their family');

SELECT tests.act_as_admin();
SELECT is((SELECT count(*)::int FROM internal.ledger_discrepancies()), 0, 'ledger consistent');

SELECT * FROM finish();
ROLLBACK;
