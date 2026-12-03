-- Read functions for the apps: chores list, notifications, parent's kids view.
BEGIN;
SELECT plan(16);
SELECT tests.standard_family();

SELECT tests.act_as('u_pat');
SELECT tests.ok(api.create_chore(tests.fam('fam'), 'Trash', 300, 'once', NULL, tests.id('kim'), NULL, NULL));
SELECT tests.ok(api.create_chore(tests.fam('fam'), 'Dishes', 100, 'daily', NULL, NULL, NULL, NULL));
SELECT tests.ok(api.create_chore(tests.fam('fam'), 'Mow', 500, 'once', NULL, tests.id('kai'), NULL, NULL));
SELECT tests.ok(api.set_allowance(tests.fam('fam'), tests.id('kim'), 1000, 'weekly', 5, NULL));
SELECT tests.ok(api.set_send_limit(tests.fam('fam'), tests.id('kim'), 2500));
SELECT tests.ok(api.pay(tests.fam('fam'), tests.id('kim'), 700, NULL, '1111', tests.key()));

-- Chores ------------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.put('c', api.chores(tests.fam('fam')));
SELECT is(jsonb_array_length(tests.get('c') -> 'occurrences'), 2, 'kim sees her chore and the open one, not Kai''s');
SELECT ok(tests.get('c') -> 'templates' = '[]'::jsonb, 'kids get no chore templates');
SELECT is((SELECT count(*)::int FROM jsonb_array_elements(tests.get('c') -> 'occurrences') o WHERE o -> 'assignee' = 'null'::jsonb), 1,
  'the open chore has no assignee yet');
SELECT tests.act_as('u_pat');
SELECT tests.put('cp', api.chores(tests.fam('fam')));
SELECT is(jsonb_array_length(tests.get('cp') -> 'occurrences'), 3, 'parents see every chore');
SELECT is(jsonb_array_length(tests.get('cp') -> 'templates'), 3, 'parents get the chore templates to manage');

-- Notifications ------------------------------------------------------------------------
SELECT tests.act_as('u_kim');
SELECT tests.put('n', api.notifications(tests.fam('fam'), NULL, 50));
SELECT is(jsonb_array_length(tests.get('n') -> 'items'), 2, 'kim''s notifications: chore assigned, got paid');
SELECT is(tests.get('n') -> 'items' -> 0 ->> 'kind', 'payment_received', 'newest first');
SELECT is(jsonb_array_length(api.notifications(tests.fam('fam'), (tests.get('n') -> 'items' -> 0 ->> 'seq')::bigint, 50) -> 'items'),
  1, 'paging with a cursor returns the older one');
SELECT tests.ok(api.mark_notifications_read(tests.fam('fam'), NULL));
SELECT is((api.home(tests.fam('fam')) ->> 'unread_notifications')::int, 0, 'mark read with no cutoff marks everything');

-- Kids view (parents) ---------------------------------------------------------------------
SELECT throws_ok($$ SELECT api.kids(tests.fam('fam')) $$, 'P0001', 'parent_only', 'kids cannot see the kids view');
SELECT tests.act_as('u_sam');
SELECT tests.put('k', api.kids(tests.fam('fam')));
SELECT is(jsonb_array_length(tests.get('k') -> 'kids'), 2, 'both kids listed');
SELECT tests.put('kim_row', (SELECT k FROM jsonb_array_elements(tests.get('k') -> 'kids') k WHERE k ->> 'handle' = 'kim'));
SELECT is((tests.get('kim_row') ->> 'cash_cents')::bigint, 700::bigint, 'with balances');
SELECT is((tests.get('kim_row') ->> 'daily_send_limit_cents')::bigint, 2500::bigint, 'and controls');
SELECT is(tests.get('kim_row') -> 'allowance' ->> 'amount_cents', '1000', 'and allowance');
SELECT is((tests.get('kim_row') ->> 'has_pin')::boolean, true, 'and PIN status');

SELECT tests.standard_family('x_');
SELECT tests.act_as('x_u_pat');
SELECT throws_ok($$ SELECT api.chores(tests.fam('fam')) $$, 'P0001', 'not_a_member', 'other families get nothing');

SELECT * FROM finish();
ROLLBACK;
