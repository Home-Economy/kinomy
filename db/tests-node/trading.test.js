// Concurrency tests for trading: parallel ingests, cancel vs. fill, two
// fills racing for the same Cash, margin call vs. a kid's cover.
// Run by `npm run test:db` after the pgTAP suite, against kinomy_test.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import pg from 'pg';

const URL = process.env.TEST_DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:54329/kinomy_test';
const pool = new pg.Pool({ connectionString: URL, max: 30 });
const run = randomUUID().slice(0, 6).toUpperCase();

async function inTxn(role, claims, sql, params) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await client.query(`SET LOCAL ROLE ${role}`);
    if (claims) await client.query("SELECT set_config('request.jwt.claims', $1, true)", [JSON.stringify(claims)]);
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

const as = (sub, sql, params = []) => inTxn('kinomy_user', { sub }, sql, params);
const svc = (sql, params = []) => inTxn('kinomy_service', null, sql, params);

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
const user = (name) => `u_${name}_t${run}`;
const sym = (s) => `${s}${run}`;

async function balance(name, type = 'cash') {
  const [row] = await admin('SELECT balance_cents FROM accounts WHERE membership_id = $1 AND type = $2', [ids[name], type]);
  return Number(row.balance_cents);
}

async function setCash(name, cents) {
  const delta = cents - (await balance(name));
  if (delta === 0) return;
  await as(user('pat'), 'SELECT api.' + (delta > 0 ? 'pay' : 'charge') + '($1, $2, $3, NULL, $4, $5)',
    [fam, ids[name], Math.abs(delta), '1111', randomUUID()]).then(ok);
}

const at = (msFromNow) => new Date(Date.now() + msFromNow).toISOString();

const ingest = (symbol, price, time = at(1000)) =>
  svc('SELECT service.ingest_trades($1, $2::numeric[], $3::timestamptz[], $4::numeric[])',
    [symbol, [String(price)], [time], ['1']]);

const place = (name, symbol, side, type, amount, qty, limit = null, stop = null) =>
  as(user(name), "SELECT api.place_order($1, $2, $3, $4, $5, $6, $7, $8, '1234', $9)",
    [fam, symbol, side, type, amount, qty, limit, stop, randomUUID()]).then(ok).then((r) => r.order);

async function instrument(symbol, price) {
  await admin(`INSERT INTO instruments (symbol, name, kind, exchange, fractionable, shortable, feed, vendor_symbol)
               VALUES ($1, $1, 'stock', 'NASDAQ', true, true, 'alpaca', $1)`, [symbol]);
  await ingest(symbol, price, at(-500));
}

async function order(id) {
  const [row] = await admin('SELECT * FROM orders WHERE id = $1', [id]);
  return row;
}

async function txnCount(orderId) {
  const [{ n }] = await admin("SELECT count(*)::int AS n FROM transactions WHERE metadata ->> 'order_id' = $1", [orderId]);
  return n;
}

before(async () => {
  const f = ok(await as(user('pat'), "SELECT api.create_family('Traders', 'Pat', 'pat', 'UTC')"));
  fam = f.family_id;
  ok(await as(user('pat'), "SELECT api.set_pin($1, '1111')", [fam]));
  for (const kid of ['kim', 'kai']) {
    const inv = ok(await as(user('pat'), "SELECT api.create_invite($1, 'kid')", [fam]));
    const m = ok(await as(user(kid), 'SELECT api.redeem_invite($1, $2, $3)', [inv.token, kid, kid]));
    ids[kid] = m.membership_id;
    ok(await as(user(kid), "SELECT api.set_pin($1, '1234')", [fam]));
  }
  await admin('UPDATE families SET stocks_enabled = true WHERE id = $1', [fam]);
  await admin('UPDATE memberships SET investing_cap_pct = 100, shorting_enabled = true WHERE family_id = $1', [fam]);
});

after(async () => {
  const bad = await admin('SELECT * FROM internal.ledger_discrepancies()');
  assert.equal(bad.length, 0, 'cached balances match the ledger after all races');
  const [{ sum }] = await admin('SELECT coalesce(sum(amount_cents), 0)::bigint AS sum FROM entries WHERE family_id = $1', [fam]);
  assert.equal(Number(sum), 0, 'every family entry balances');
  await pool.end();
});

test('parallel ingests fill once', async () => {
  const s = sym('PI');
  await instrument(s, 100);
  await setCash('kim', 10000);
  const o = await place('kim', s, 'buy', 'market', 500, null);
  const results = await Promise.allSettled(Array.from({ length: 10 }, () => ingest(s, 100, at(1000))));
  assert.equal(results.filter((r) => r.status === 'rejected').length, 0);
  assert.equal((await order(o.id)).status, 'filled');
  const [{ n }] = await admin(
    "SELECT count(*)::int AS n FROM transactions WHERE kind = 'trade_buy' AND metadata ->> 'order_id' = $1", [o.id]);
  assert.equal(n, 1, 'exactly one trade_buy for the order');
});

test('cancel races fill', async () => {
  const s = sym('CR');
  await instrument(s, 100);
  await setCash('kim', 100000);
  for (let round = 0; round < 20; round++) {
    const o = await place('kim', s, 'buy', 'limit', null, '0.01', '100');
    await Promise.allSettled([
      as(user('kim'), 'SELECT api.cancel_order($1, $2)', [fam, o.id]),
      ingest(s, 99, at(1000)),
    ]);
    const row = await order(o.id);
    const n = await txnCount(o.id);
    if (row.status === 'canceled') assert.equal(n, 0, `round ${round}: canceled order posted nothing`);
    else {
      assert.equal(row.status, 'filled', `round ${round}: order closed one way or the other`);
      assert.equal(n, 1, `round ${round}: filled exactly once`);
    }
  }
});

test('two fills racing for the same cash', async () => {
  const s = sym('TF');
  await instrument(s, 100);
  await setCash('kai', 1000);
  const a = await place('kai', s, 'buy', 'limit', null, '0.08', '100');
  // Free the first reservation so a second order that Cash can't also cover exists.
  await admin('UPDATE orders SET reserve_cents = 0 WHERE id = $1', [a.id]);
  const b = await place('kai', s, 'buy', 'limit', null, '0.08', '100');
  await Promise.allSettled([ingest(s, 100, at(1000)), ingest(s, 100, at(1100))]);
  const rows = [await order(a.id), await order(b.id)];
  assert.equal(rows.filter((r) => r.status === 'filled').length, 1, 'one filled');
  const canceled = rows.filter((r) => r.status === 'canceled');
  assert.equal(canceled.length, 1, 'one canceled');
  assert.equal(canceled[0].cancel_reason, 'insufficient_funds');
  assert.equal(await balance('kai'), 200, 'Cash never went negative');
});

test('margin call vs. kid cover race', async () => {
  const s = sym('MC');
  await instrument(s, 100);
  await setCash('kim', 100000);
  const short = await place('kim', s, 'short', 'market', null, '1');
  await ingest(s, 100, at(500));
  assert.equal((await order(short.id)).status, 'filled');
  const cover = await place('kim', s, 'cover', 'limit', null, '1', '200');
  // Both trades cross the cover limit and the 120% margin trigger.
  await Promise.allSettled([ingest(s, 130, at(1000)), ingest(s, 131, at(1100))]);
  const [{ n }] = await admin(
    `SELECT count(*)::int AS n FROM transactions
     WHERE kind IN ('short_cover', 'margin_call') AND metadata ->> 'symbol' = $1`, [s]);
  assert.equal(n, 1, 'the short was closed exactly once');
  const [{ p }] = await admin(
    'SELECT count(*)::int AS p FROM positions p JOIN instruments i ON i.id = p.instrument_id WHERE i.symbol = $1', [s]);
  assert.equal(p, 0, 'no position left');
  assert.ok(['filled', 'canceled'].includes((await order(cover.id)).status));
});
