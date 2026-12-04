// The market service (`npm run market`): streams Alpaca (IEX) and Coinbase
// trades into Postgres, where service.ingest_trades fills orders and runs
// margin calls. It only feeds prices; every money rule is in the database.
// One copy runs at a time (a Postgres advisory lock).
import pg from 'pg';
import { pool, asService } from '../db.js';
import { config, hasAlpaca } from './config.js';
import { createAlpacaStream, latestTrade as alpacaLatest } from './alpaca.js';
import { createCoinbaseStream } from './coinbase.js';
import { createIngest } from './ingest.js';
import { createSlots } from './slots.js';
import { createClock } from './clock.js';
import { syncAll } from './sync.js';
import { recordIntraday } from './snapshots.js';

const log = (msg) => console.log(`${new Date().toISOString()} ${msg}`);

if (process.env.MARKET_ENABLED === '0') {
  log('market service disabled (MARKET_ENABLED=0)');
  process.exit(0);
}

const LOCK_SQL = "SELECT pg_try_advisory_lock(hashtext('kinomy-market')) AS ok";
const lockClient = new pg.Client({
  connectionString: process.env.DATABASE_URL || 'postgres://kinomy_api:kinomy_api@127.0.0.1:54329/kinomy',
});
await lockClient.connect();
const { rows: [{ ok: locked }] } = await lockClient.query(LOCK_SQL);
if (!locked) {
  log('another market service holds the lock; exiting');
  await lockClient.end();
  await pool.end();
  process.exit(0);
}
if (!hasAlpaca()) log('no Alpaca keys: crypto only');

const clock = createClock({ log });
const ingest = createIngest({ isStockMarketOpen: clock.isOpen, log });
const alpaca = createAlpacaStream({ log, onTrade: (t) => ingest.push(t.symbol, 'alpaca', t) });
let lastCoinbaseBeat = 0;
const coinbase = createCoinbaseStream({
  log,
  onTrade: (t) => ingest.push(t.symbol, 'coinbase', t),
  onHeartbeat: (time) => {
    const now = Date.now();
    if (now - lastCoinbaseBeat < 1000) return;
    lastCoinbaseBeat = now;
    ingest.heartbeat('coinbase', time);
  },
});
const slots = createSlots({ alpaca, coinbase, log });

// REST lookups for stock symbols without a stream slot (deduplicated by
// trade time, so a quiet symbol doesn't add the same trade again).
const lastRestTrade = new Map();
async function pollRest(symbol) {
  if (!clock.isOpen()) return;
  try {
    const t = await alpacaLatest(symbol);
    if (t && lastRestTrade.get(symbol) !== t.time) {
      lastRestTrade.set(symbol, t.time);
      ingest.push(symbol, 'alpaca', t, 'rest');
    }
  } catch (err) {
    log(`rest ${symbol}: ${err.message}`);
  }
}

let recomputeTimer = null;
function scheduleRecompute() {
  clearTimeout(recomputeTimer);
  recomputeTimer = setTimeout(() => slots.recompute().catch((err) => log(`slots: ${err.message}`)), 500);
}

// New orders: make sure their symbol has a price, then try to fill at once.
async function onOrder(msg) {
  scheduleRecompute();
  if (msg.action !== 'placed') return;
  if (msg.feed === 'alpaca' && !slots.isStreamed(msg.symbol)) {
    await pollRest(msg.symbol);
    await ingest.flush();
  }
  try {
    await asService((c) => c.query('SELECT service.try_fill_order($1)', [msg.order_id]));
  } catch (err) {
    log(`try_fill ${msg.order_id}: ${err.message}`);
  }
}

lockClient.on('notification', (msg) => {
  if (msg.channel !== 'kinomy_orders') return;
  try {
    onOrder(JSON.parse(msg.payload)).catch((err) => log(`order: ${err.message}`));
  } catch {
    // ignore malformed payloads
  }
});
lockClient.on('error', (err) => {
  // Losing this connection loses the lock: stop rather than run twice.
  log(`lock connection lost: ${err.message}`);
  shutdown(1);
});
await lockClient.query('LISTEN kinomy_orders');

// Daily sync at 06:00 New York (and once at start).
let lastSyncDay = '';
async function maybeSync(force = false) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-US', {
    timeZone: 'America/New_York', hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit',
  }).formatToParts(new Date()).map((p) => [p.type, p.value]));
  const day = `${parts.year}-${parts.month}-${parts.day}`;
  if (!force && (parts.hour !== '06' || lastSyncDay === day)) return;
  lastSyncDay = day;
  await syncAll(log);
  scheduleRecompute();
}

await clock.refresh();
await maybeSync(true);
await slots.recompute();
ingest.start();
alpaca.start();
coinbase.start();

const timers = [
  setInterval(() => slots.recompute().catch((err) => log(`slots: ${err.message}`)), config.slotsMs),
  setInterval(() => clock.refresh(), config.clockMs),
  setInterval(() => maybeSync().catch((err) => log(`sync: ${err.message}`)), 60_000),
  setInterval(() => { for (const s of slots.polled()) pollRest(s); }, config.pollMs),
  setInterval(() => recordIntraday(log), config.snapshotMs),
];
log('market service running');

let stopping = false;
async function shutdown(code = 0) {
  if (stopping) return;
  stopping = true;
  timers.forEach(clearInterval);
  alpaca.stop();
  coinbase.stop();
  await ingest.stop().catch(() => {});
  await lockClient.query("SELECT pg_advisory_unlock(hashtext('kinomy-market'))").catch(() => {});
  await lockClient.end().catch(() => {});
  await pool.end().catch(() => {});
  process.exit(code);
}
process.on('SIGINT', () => shutdown(0));
process.on('SIGTERM', () => shutdown(0));
