// Concurrency tests for the ledger: real parallel connections, committed data.
// Run by `npm run test:db` after the pgTAP suite, against kinomy_test.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import pg from 'pg';

const URL = process.env.TEST_DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:54329/kinomy_test';
const pool = new pg.Pool({ connectionString: URL, max: 30 });
const run = randomUUID().slice(0, 8);

// Calls an api function the way the Express API will: one transaction, the
// restricted role, and the caller's Clerk claims.
async function as(sub, sql, params = []) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await client.query('SET LOCAL ROLE kinomy_user');
    await client.query("SELECT set_config('request.jwt.claims', $1, true)", [JSON.stringify({ sub })]);
    const { rows } = await client.query(sql, params);
    await client.query('COMMIT');
    return rows[0] ? Object.values(rows[0])[0] : undefined;
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

async function admin(sql, params = []) {
  const { rows } = await pool.query(sql, params);
  return rows;
}

const ok = (r) => {
  if (!r?.ok) throw new Error(`expected ok, got ${JSON.stringify(r)}`);
  return r;
};

let fam;
const ids = {};
const user = (name) => `u_${name}_${run}`;

async function balance(name, type = 'cash') {
  const [row] = await admin('SELECT balance_cents FROM accounts WHERE membership_id = $1 AND type = $2', [ids[name], type]);
  return Number(row.balance_cents);
}

async function setCash(name, cents) {
  const current = await balance(name);
  const delta = cents - current;
  if (delta === 0) return;
  await as(user('pat'), 'SELECT api.' + (delta > 0 ? 'pay' : 'charge') + '($1, $2, $3, NULL, $4, $5)',
    [fam, ids[name], Math.abs(delta), '1111', randomUUID()]).then(ok);
}

const pay = (from, to, cents, key = randomUUID()) =>
  as(user(from), 'SELECT api.pay($1, $2, $3, NULL, $4, $5)', [fam, ids[to], cents, '1234', key]);

before(async () => {
  const f = ok(await as(user('pat'), "SELECT api.create_family('Race', 'Pat', 'pat', 'UTC')"));
  fam = f.family_id;
  ids.pat = f.membership_id;
  ok(await as(user('pat'), "SELECT api.set_pin($1, '1111')", [fam]));
  for (const kid of ['kim', 'kai']) {
    const inv = ok(await as(user('pat'), "SELECT api.create_invite($1, 'kid')", [fam]));
    const m = ok(await as(user(kid), 'SELECT api.redeem_invite($1, $2, $3)', [inv.token, kid, kid]));
    ids[kid] = m.membership_id;
    ok(await as(user(kid), "SELECT api.set_pin($1, '1234')", [fam]));
  }
});

after(async () => {
  const bad = await admin('SELECT * FROM internal.ledger_discrepancies()');
  assert.equal(bad.length, 0, 'cached balances match the ledger after all races');
  await pool.end();
});

test('parallel spends cannot overdraw', async () => {
  await setCash('kim', 1000);
  await setCash('kai', 0);
  const results = await Promise.allSettled(Array.from({ length: 10 }, () => pay('kim', 'kai', 300)));
  const wins = results.filter((r) => r.status === 'fulfilled');
  const losses = results.filter((r) => r.status === 'rejected');
  assert.equal(wins.length, 3, '3 x $3 fit in $10');
  assert.ok(losses.every((r) => r.reason.message === 'insufficient_funds'));
  assert.equal(await balance('kim'), 100);
  assert.equal(await balance('kai'), 900);
});

test('the same idempotency key fired in parallel charges once', async () => {
  await setCash('kim', 1000);
  await setCash('kai', 0);
  const key = randomUUID();
  const results = await Promise.all(Array.from({ length: 8 }, () => pay('kim', 'kai', 250, key)));
  const txns = new Set(results.map((r) => r.transaction_id));
  assert.equal(txns.size, 1, 'every caller got the same transaction');
  assert.equal(await balance('kim'), 750);
  assert.equal(await balance('kai'), 250);
});

test('daily send limit holds under parallel sends', async () => {
  await admin('UPDATE memberships SET daily_send_limit_cents = NULL WHERE id = $1', [ids.kim]);
  await setCash('kim', 5000);
  // Sends earlier in these tests count toward today; set the limit 500 above them.
  const [{ sent }] = await admin(
    'SELECT internal.sent_today_cents(m) AS sent FROM memberships m WHERE id = $1', [ids.kim]);
  await admin('UPDATE memberships SET daily_send_limit_cents = $2 WHERE id = $1', [ids.kim, Number(sent) + 500]);
  const results = await Promise.allSettled(Array.from({ length: 10 }, () => pay('kim', 'kai', 100)));
  const wins = results.filter((r) => r.status === 'fulfilled');
  assert.equal(wins.length, 5, 'exactly $5 more could be sent');
  assert.ok(results.filter((r) => r.status === 'rejected').every((r) => r.reason.message === 'daily_limit_exceeded'));
  await admin('UPDATE memberships SET daily_send_limit_cents = NULL WHERE id = $1', [ids.kim]);
});

test('payments in opposite directions do not deadlock', async () => {
  await setCash('kim', 5000);
  await setCash('kai', 5000);
  const jobs = [];
  for (let i = 0; i < 20; i++) {
    jobs.push(pay('kim', 'kai', 10));
    jobs.push(pay('kai', 'kim', 10));
  }
  const results = await Promise.allSettled(jobs);
  const failures = results.filter((r) => r.status === 'rejected');
  assert.equal(failures.length, 0, failures.map((f) => f.reason.message).join(', '));
  assert.equal((await balance('kim')) + (await balance('kai')), 10000, 'money is conserved');
});

test('a request accepted twice in parallel pays once', async () => {
  await setCash('kim', 1000);
  await setCash('kai', 0);
  const req = ok(await as(user('kai'), 'SELECT api.request_money($1, $2, 400, NULL, $3)', [fam, ids.kim, randomUUID()]));
  const results = await Promise.allSettled(Array.from({ length: 6 }, () =>
    as(user('kim'), "SELECT api.respond_request($1, $2, true, '1234', $3)", [fam, req.request_id, randomUUID()])));
  assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
  assert.ok(results.filter((r) => r.status === 'rejected').every((r) => r.reason.message === 'request_not_pending'));
  assert.equal(await balance('kim'), 600);
  assert.equal(await balance('kai'), 400);
});

test('parallel wrong PINs lock after exactly 5', async () => {
  const results = await Promise.all(Array.from({ length: 8 }, () =>
    as(user('kai'), "SELECT api.pay($1, $2, 1, NULL, '0000', $3)", [fam, ids.kim, randomUUID()])));
  const wrong = results.filter((r) => r.error === 'wrong_pin').length;
  const locked = results.filter((r) => r.error === 'pin_locked').length;
  assert.equal(wrong, 4);
  assert.equal(locked, 4, 'the 5th attempt locks and the rest are refused');
  const [{ n }] = await admin("SELECT count(*)::int AS n FROM notifications WHERE kind = 'pin_locked' AND family_id = $1", [fam]);
  assert.equal(n, 1, 'the parent is notified once');
});
