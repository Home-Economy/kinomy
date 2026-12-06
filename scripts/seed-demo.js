// Local demo data for screenshots and visual QA. Never run against production.
//
//   DEMO_DATABASE_URL=postgres://postgres:postgres@127.0.0.1:54329/kinomy_demo node scripts/seed-demo.js
//
// Creates (or recreates) the kinomy_demo database, migrates it, and builds the
// fictional Park family through the same api.* functions the apps call:
//   Alex (parent, PIN 1111)  dev user id: demo_alex
//   Sam  (teen,   PIN 1234)  dev user id: demo_sam
//   Jamie (teen,  PIN 1234)  dev user id: demo_jamie
// Sign in locally with KINOMY_DEV_AUTH=1 on the API and VITE_DEV_USER=<id> on the web app.
import pg from 'pg';
import { migrate } from './migrate.js';

const ADMIN_URL = process.env.DEMO_ADMIN_URL || 'postgres://postgres:postgres@127.0.0.1:54329/postgres';
const DEMO_URL = process.env.DEMO_DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:54329/kinomy_demo';
const dbName = new URL(DEMO_URL).pathname.slice(1);
if (!/^kinomy_demo\w*$/.test(dbName)) throw new Error('The demo database name must start with kinomy_demo');
if (process.env.NODE_ENV === 'production') throw new Error('Refusing to seed demo data in production');

const admin = new pg.Client({ connectionString: ADMIN_URL });
await admin.connect();
await admin.query(`DROP DATABASE IF EXISTS ${dbName} WITH (FORCE)`);
await admin.query(`CREATE DATABASE ${dbName}`);
await admin.end();
await migrate(DEMO_URL, { log: () => {} });

const db = new pg.Client({ connectionString: DEMO_URL });
await db.connect();
let n = 0;
const key = () => `demo-seed-${++n}`;

/** Call api.<fn> as a signed-in user, the way the API does. */
async function as(sub, fn, args = []) {
  await db.query('BEGIN');
  try {
    await db.query("SELECT set_config('request.jwt.claims', $1, true)", [JSON.stringify({ sub })]);
    await db.query('SET LOCAL ROLE kinomy_user');
    const params = args.map((_, i) => `$${i + 1}`).join(', ');
    const { rows } = await db.query(`SELECT api.${fn}(${params}) AS r`, args);
    await db.query('COMMIT');
    const r = rows[0].r;
    if (r && typeof r === 'object' && r.ok === false) throw new Error(`${fn}: ${JSON.stringify(r)}`);
    return r;
  } catch (err) {
    await db.query('ROLLBACK');
    throw err;
  }
}

const ALEX = 'demo_alex';
const SAM = 'demo_sam';
const JAMIE = 'demo_jamie';

const fam = await as(ALEX, 'create_family', ['Park', 'Alex', 'alex', 'America/Chicago']);
const F = fam.family_id;
await as(ALEX, 'set_pin', [F, '1111']);
await as(ALEX, 'update_family', [F, 'Park', 'America/Chicago', 400]); // 4% a year on savings

async function addKid(sub, name, handle) {
  const inv = await as(ALEX, 'create_invite', [F, 'kid']);
  const m = await as(sub, 'redeem_invite', [inv.token, name, handle]);
  await as(sub, 'set_pin', [F, '1234']);
  return m.membership_id;
}
const sam = await addKid(SAM, 'Sam', 'sam');
const jamie = await addKid(JAMIE, 'Jamie', 'jamie');

// Allowances: $15 a week on Fridays.
await as(ALEX, 'set_allowance', [F, sam, 1500, 'weekly', 5, null]);
await as(ALEX, 'set_allowance', [F, jamie, 1500, 'weekly', 5, null]);

// Past allowances and a chore payout, paid by the parent.
await as(ALEX, 'pay', [F, sam, 1500, 'Weekly allowance', '1111', key()]);
await as(ALEX, 'pay', [F, jamie, 1500, 'Weekly allowance', '1111', key()]);
await as(ALEX, 'pay', [F, jamie, 1500, 'Weekly allowance', '1111', key()]);

// A chore, done and approved: Sam washes the car for $10.
const car = await as(ALEX, 'create_chore', [F, 'Wash the car', 1000, 'once', null, sam, null, null]);
const chores = await as(SAM, 'chores', [F]);
const carOcc = findOccurrence(chores, car.chore_id);
if (carOcc) {
  await as(SAM, 'claim_chore', [F, carOcc]).catch(() => {});
  await as(SAM, 'submit_chore', [F, carOcc, null, 'Inside and out']);
  await as(ALEX, 'approve_chore', [F, carOcc, '1111', key()]);
}

// Open chores, and one waiting for approval.
await as(ALEX, 'create_chore', [F, 'Take out the recycling', 300, 'weekly', [2], null, null, null]);
await as(ALEX, 'create_chore', [F, 'Walk Biscuit', 250, 'daily', null, jamie, null, null]);
const lawn = await as(ALEX, 'create_chore', [F, 'Mow the front lawn', 1200, 'once', null, null, null, null]);
const lawnOcc = findOccurrence(await as(JAMIE, 'chores', [F]), lawn.chore_id);
if (lawnOcc) {
  await as(JAMIE, 'claim_chore', [F, lawnOcc]);
  await as(JAMIE, 'submit_chore', [F, lawnOcc, null, 'Edges too']);
}

// The family store.
const snack = await as(ALEX, 'save_store_item', [F, null, 'Snack from the pantry', '🍪', null, 250, null, true]);
await as(ALEX, 'save_store_item', [F, null, 'Extra hour of screen time', '🎮', null, 400, null, true]);
await as(ALEX, 'save_store_item', [F, null, 'Pick Friday dinner', '🍕', null, 800, 4, true]);
await as(ALEX, 'save_store_item', [F, null, 'Skip one chore', '🧺', null, 600, 2, true]);
await as(SAM, 'buy_item', [F, snack.item_id, 1, 250, '1234', key()]);

// Sam saves $5 and pays Jamie back for a movie ticket.
await as(SAM, 'move_to_savings', [F, 500, key()]);
await as(SAM, 'pay', [F, jamie, 300, 'Movie ticket', '1234', key()]);
// Jamie asks Sam for half the pizza.
await as(JAMIE, 'request_money', [F, sam, 450, 'Half the pizza', key()]);

await db.end();
console.log(`Seeded the Park family in ${dbName}: family ${F}`);

function findOccurrence(list, choreId) {
  const rows = [list?.occurrences, list?.mine, list?.open, list?.to_review, list?.waiting, list?.upcoming, Array.isArray(list) ? list : null]
    .filter(Array.isArray)
    .flat();
  return rows.find((o) => o.chore_id === choreId)?.occurrence_id ?? rows.find((o) => o.chore_id === choreId)?.id ?? null;
}
