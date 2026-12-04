// Daily instrument sync (Alpaca active US equities on allowed exchanges,
// Coinbase USD products that are online), retiring what disappeared, and
// split checks for held or ordered stocks.
import { asService } from '../db.js';
import { config, hasAlpaca } from './config.js';
import * as alpaca from './alpaca.js';
import * as coinbase from './coinbase.js';
import { popularRank } from './popular.js';

// A partial vendor response must not retire the whole universe.
const MIN_ROWS = { alpaca: 1000, coinbase: 20 };

async function upsert(rows) {
  let n = 0;
  for (let i = 0; i < rows.length; i += 1000) {
    const chunk = rows.slice(i, i + 1000);
    const { rows: [r] } = await asService((c) => c.query('SELECT service.upsert_instruments($1) AS n', [JSON.stringify(chunk)]));
    n += r.n;
  }
  return n;
}

async function retire(feed, before, log) {
  const { rows } = await asService((c) => c.query('SELECT symbol FROM service.retire_instruments($1, $2)', [feed, before]));
  for (const { symbol } of rows) {
    try {
      await asService((c) => c.query("SELECT service.close_out_instrument($1, 'not_tradable')", [symbol]));
      log(`sync: closed out ${symbol}`);
    } catch (err) {
      log(`sync: close-out ${symbol}: ${err.message}`);
    }
  }
}

export async function syncAlpaca(log = console.log) {
  if (!hasAlpaca()) return;
  const started = new Date();
  const list = await alpaca.assets();
  const rows = list
    .filter((a) => a.tradable && config.exchanges.has(a.exchange) && a.status === 'active')
    .map((a) => ({
      symbol: a.symbol,
      name: a.name,
      kind: /\bETF\b|\bETN\b|\bTrust\b.*\bShares\b|ProShares|iShares|SPDR|Vanguard/i.test(a.name || '') ? 'etf' : 'stock',
      exchange: a.exchange,
      fractionable: Boolean(a.fractionable),
      shortable: Boolean(a.shortable && a.easy_to_borrow),
      tradable: true,
      feed: 'alpaca',
      vendor_symbol: a.symbol,
      popular_rank: popularRank(a.symbol),
    }));
  const n = await upsert(rows);
  log(`sync: ${n} stocks and ETFs`);
  if (rows.length >= MIN_ROWS.alpaca) await retire('alpaca', started, log);
}

export async function syncCoinbase(log = console.log) {
  const started = new Date();
  const [list, currencies] = await Promise.all([coinbase.products(), coinbase.currencies().catch(() => [])]);
  const names = new Map(currencies.map((c) => [c.id, c.name]));
  const rows = list
    .filter((p) => p.quote_currency === 'USD' && p.status === 'online' && !p.trading_disabled)
    .map((p) => ({
      symbol: p.id,
      name: names.get(p.base_currency) || p.base_currency,
      kind: 'crypto',
      exchange: 'COINBASE',
      fractionable: true,
      shortable: false,
      tradable: true,
      feed: 'coinbase',
      vendor_symbol: p.id,
      popular_rank: popularRank(p.id),
    }));
  const n = await upsert(rows);
  log(`sync: ${n} coins`);
  if (rows.length >= MIN_ROWS.coinbase) await retire('coinbase', started, log);
}

// Splits with an ex-date today (New York) for held or ordered stocks.
export async function syncSplits(log = console.log) {
  if (!hasAlpaca()) return;
  const { rows } = await asService((c) => c.query('SELECT symbol FROM service.splits_needed()'));
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York' }).format(new Date());
  const found = await alpaca.splits(rows.map((r) => r.symbol), today, today);
  for (const s of found) {
    try {
      const { rows: [r] } = await asService((c) => c.query(
        'SELECT service.apply_split($1, $2::date, $3::numeric / $4::numeric) AS r', [s.symbol, s.exDate, s.newRate, s.oldRate]));
      if (r.r.applied) log(`sync: split ${s.symbol} ${s.newRate}:${s.oldRate}`);
    } catch (err) {
      log(`sync: split ${s.symbol}: ${err.message}`);
    }
  }
}

export async function syncAll(log = console.log) {
  for (const [name, fn] of [['coinbase', syncCoinbase], ['alpaca', syncAlpaca], ['splits', syncSplits]]) {
    try {
      await fn(log);
    } catch (err) {
      log(`sync ${name}: ${err.message}`);
    }
  }
}
