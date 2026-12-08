// Database access. The API logs in as kinomy_api, which has no privileges of
// its own: every request runs in a transaction that switches to kinomy_user
// (row-level security, api.* functions only) with the caller's Clerk id, or to
// kinomy_service for trusted server work.
import pg from 'pg';

// bigint (cents, seq) as JS numbers: all amounts are capped well below 2^53.
pg.types.setTypeParser(pg.types.builtins.INT8, (v) => Number(v));

export const pool = new pg.Pool({
  connectionString: process.env.DATABASE_URL || 'postgres://kinomy_api:kinomy_api@127.0.0.1:54329/kinomy',
  max: Number(process.env.DATABASE_POOL_SIZE || 20),
  statement_timeout: Number(process.env.DATABASE_STATEMENT_TIMEOUT_MS || 15_000),
});

const ROLES = new Set(['kinomy_user', 'kinomy_service']);

async function withRole(role, claims, fn, { readOnly = false } = {}) {
  if (!ROLES.has(role)) throw new Error(`unknown role ${role}`);
  const client = await pool.connect();
  try {
    // Combine BEGIN + SET LOCAL ROLE into one DB round trip.
    const begin = readOnly ? 'BEGIN READ ONLY' : 'BEGIN';
    await client.query(`${begin}; SET LOCAL ROLE ${role}`);
    if (claims) {
      await client.query("SELECT set_config('request.jwt.claims', $1, true)", [JSON.stringify(claims)]);
    }
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

export const asUser = (userId, fn, opts) => withRole('kinomy_user', { sub: userId }, fn, opts);
export const asService = (fn, opts) => withRole('kinomy_service', null, fn, opts);

const NAME = /^[a-z_]+$/;

function buildCallExpr(fn, args, paramOffset) {
  if (!NAME.test(fn)) throw new Error(`bad function name ${fn}`);
  const keys = Object.keys(args).filter((k) => args[k] !== undefined);
  for (const k of keys) if (!NAME.test(k)) throw new Error(`bad argument name ${k}`);
  const argSql = keys.map((k, i) => `p_${k} => $${paramOffset + i}`).join(', ');
  return { expr: `api.${fn}(${argSql})`, values: keys.map((k) => args[k]) };
}

// Calls api.<fn> with named arguments; omitted arguments take their SQL defaults.
// Folds set_config into a MATERIALIZED CTE so the whole RPC takes 3 DB round trips
// (BEGIN+SET ROLE, set_config+api.<fn>, COMMIT) instead of 5.
export async function callApi(userId, fn, args = {}, { readOnly = false } = {}) {
  const { expr, values } = buildCallExpr(fn, args, 2);
  const sql = `WITH _claims AS MATERIALIZED (SELECT set_config('request.jwt.claims', $1, true)) SELECT ${expr} AS result FROM _claims`;
  const params = [JSON.stringify({ sub: userId }), ...values];
  const { rows } = await withRole('kinomy_user', null, (c) => c.query(sql, params), { readOnly });
  return rows[0].result;
}

// Calls multiple read-only api.* functions in a single READ ONLY transaction
// and a single SQL round trip. If any call raises an error (e.g. a speculative
// startup fetch for a stale family_id), falls back to per-call SAVEPOINTs so
// every other call in the batch still succeeds. The fallback is read-write so
// `me` can create a first-time caller's users row.
export async function callApiBatch(userId, calls) {
  if (!calls.length) return [];
  const claimsJson = JSON.stringify({ sub: userId });
  const params = [claimsJson];
  const exprs = calls.map((call, idx) => {
    const { expr, values } = buildCallExpr(call.fn, call.args || {}, params.length + 1);
    params.push(...values);
    return `${expr} AS r${idx}`;
  });
  const sql = `WITH _claims AS MATERIALIZED (SELECT set_config('request.jwt.claims', $1, true)) SELECT ${exprs.join(', ')} FROM _claims`;

  try {
    const { rows } = await withRole('kinomy_user', null, (c) => c.query(sql, params), { readOnly: true });
    const row = rows[0];
    return calls.map((_, idx) => ({ ok: true, result: row[`r${idx}`] }));
  } catch {
    return withRole('kinomy_user', { sub: userId }, async (c) => {
      const out = [];
      for (let i = 0; i < calls.length; i++) {
        const { expr, values } = buildCallExpr(calls[i].fn, calls[i].args || {}, 1);
        const sp = `sp_${i}`;
        await c.query(`SAVEPOINT ${sp}`);
        try {
          const { rows } = await c.query(`SELECT ${expr} AS result`, values);
          await c.query(`RELEASE SAVEPOINT ${sp}`);
          out.push({ ok: true, result: rows[0].result });
        } catch (err) {
          await c.query(`ROLLBACK TO SAVEPOINT ${sp}`);
          out.push({ ok: false, error: err });
        }
      }
      return out;
    });
  }
}
