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

async function withRole(role, claims, fn) {
  if (!ROLES.has(role)) throw new Error(`unknown role ${role}`);
  const client = await pool.connect();
  try {
    // Combine BEGIN + SET LOCAL ROLE into one DB round trip.
    await client.query(`BEGIN; SET LOCAL ROLE ${role}`);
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

export const asUser = (userId, fn) => withRole('kinomy_user', { sub: userId }, fn);
export const asService = (fn) => withRole('kinomy_service', null, fn);

const NAME = /^[a-z_]+$/;

// Calls api.<fn> with named arguments; omitted arguments take their SQL defaults.
// Folds set_config into a MATERIALIZED CTE so the whole RPC takes 3 DB round trips
// (BEGIN+SET ROLE, set_config+api.<fn>, COMMIT) instead of 5.
export async function callApi(userId, fn, args = {}) {
  if (!NAME.test(fn)) throw new Error(`bad function name ${fn}`);
  const keys = Object.keys(args).filter((k) => args[k] !== undefined);
  for (const k of keys) if (!NAME.test(k)) throw new Error(`bad argument name ${k}`);
  const argSql = keys.map((k, i) => `p_${k} => $${i + 2}`).join(', ');
  const sql = `WITH _claims AS MATERIALIZED (SELECT set_config('request.jwt.claims', $1, true)) SELECT api.${fn}(${argSql}) AS result FROM _claims`;
  const params = [JSON.stringify({ sub: userId }), ...keys.map((k) => args[k])];
  const { rows } = await withRole('kinomy_user', null, (c) => c.query(sql, params));
  return rows[0].result;
}
