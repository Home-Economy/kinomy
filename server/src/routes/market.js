// Market data for the charts and for symbols without a live stream slot.
//
// GET /api/market/bars?family_id&symbol&range[&interval]
//                                               -> { ok, bars: [{t, o, h, l, c, v}] }
//   t is unix seconds; prices and volume are decimal strings. Proxies Alpaca
//   (IEX) bars or Coinbase candles, cached in memory. With interval (5s ...
//   1w) the bars are that size over a fitting lookback and range is ignored;
//   5s and 15s bars are built from recorded trades.
// GET /api/market/stats?family_id&symbol        -> day, 52-week and all-time stats
// GET /api/market/quote?family_id&symbol        -> api.instrument(...)
//   Refreshes a stock's price by REST (at most every 5 s per symbol) when it
//   isn't streaming, then returns the instrument.
//
// Both first call api.instrument as the user, so a family without stocks
// can't read stock data through here either.
import { Router } from 'express';
import { asService, callApi } from '../db.js';
import { HttpError, sendResult } from '../errors.js';
import { hasAlpaca } from '../market/config.js';
import * as alpaca from '../market/alpaca.js';
import * as coinbase from '../market/coinbase.js';

const DAY = 86_400;
const RANGES = {
  //      Alpaca timeframe, lookback (s)   Coinbase granularity (s), lookback (s)
  '1D': { tf: '5Min', back: 5 * DAY, gran: 300, cbBack: DAY },
  '1W': { tf: '30Min', back: 7 * DAY, gran: 3600, cbBack: 7 * DAY },
  '1M': { tf: '1Hour', back: 31 * DAY, gran: 21600, cbBack: 31 * DAY },
  '3M': { tf: '1Day', back: 92 * DAY, gran: DAY, cbBack: 92 * DAY },
  '1Y': { tf: '1Day', back: 366 * DAY, gran: DAY, cbBack: 366 * DAY },
  '5Y': { tf: '1Week', back: 5 * 366 * DAY, gran: DAY, cbBack: 5 * 366 * DAY },
  ALL: { tf: '1Week', back: 30 * 366 * DAY, gran: DAY, cbBack: 12 * 366 * DAY },
};

// Candle sizes. back: lookback in seconds (stocks look further back, since
// the market is closed most of the time, then keep the latest MAX_BARS).
// merge: combine that many vendor bars (Coinbase has no 4h or 1w candles).
const INTERVALS = {
  '5s': { secs: 5, back: 30 * 60, ticks: true },
  '15s': { secs: 15, back: 90 * 60, ticks: true },
  '1m': { secs: 60, back: 6 * 3600, tf: '1Min', gran: 60 },
  '5m': { secs: 300, back: 1.5 * DAY, tf: '5Min', gran: 300 },
  '15m': { secs: 900, back: 5 * DAY, tf: '15Min', gran: 900 },
  '1h': { secs: 3600, back: 20 * DAY, tf: '1Hour', gran: 3600 },
  '4h': { secs: 4 * 3600, back: 90 * DAY, tf: '4Hour', gran: 3600, merge: true },
  '1d': { secs: DAY, back: 366 * DAY, tf: '1Day', gran: DAY },
  '1w': { secs: 7 * DAY, back: 5 * 366 * DAY, tf: '1Week', gran: DAY, merge: true },
};
const MAX_BARS = 1500;
const MONDAY = 4 * DAY; // the epoch was a Thursday

/** Folds smaller bars into buckets of secs (weeks start on Monday, UTC). */
function mergeBars(bars, secs) {
  const offset = secs === 7 * DAY ? MONDAY : 0;
  const out = [];
  for (const b of bars) {
    const t = Math.floor((b.t - offset) / secs) * secs + offset;
    const cur = out.at(-1);
    if (cur && cur.t === t) {
      if (Number(b.h) > Number(cur.h)) cur.h = b.h;
      if (Number(b.l) < Number(cur.l)) cur.l = b.l;
      cur.c = b.c;
      cur.v = String(Number(cur.v) + Number(b.v ?? 0));
    } else {
      out.push({ ...b, t });
    }
  }
  return out;
}

async function fetchIntervalBars(inst, interval) {
  const r = INTERVALS[interval];
  const now = Math.floor(Date.now() / 1000);
  const isCrypto = inst.kind === 'crypto';
  const back = isCrypto ? r.back : Math.max(r.back * 4, 4 * DAY);
  let bars;
  if (r.ticks) {
    const since = new Date((now - (isCrypto ? r.back : 2 * DAY)) * 1000).toISOString();
    const { rows } = await asService((c) => c.query('SELECT service.tick_bars($1, $2, $3) AS bars', [inst.symbol, r.secs, since]));
    bars = rows[0].bars;
  } else if (isCrypto) {
    bars = await coinbase.candles(inst.symbol, r.gran, now - back, now);
    if (r.merge) bars = mergeBars(bars, r.secs);
  } else {
    if (!hasAlpaca()) throw new HttpError(503, 'market_data_unavailable');
    bars = await alpaca.bars(inst.symbol, r.tf, new Date((now - back) * 1000).toISOString());
  }
  return bars.slice(-MAX_BARS);
}

// Small LRU: Map keeps insertion order; re-insert on hit.
const CACHE_MAX = 500;
const cache = new Map();
const inflight = new Map();
function cached(key) {
  const hit = cache.get(key);
  if (!hit || hit.expires < Date.now()) return null;
  cache.delete(key);
  cache.set(key, hit);
  return hit.value;
}
function remember(key, value, ttlMs) {
  cache.set(key, { value, expires: Date.now() + ttlMs });
  while (cache.size > CACHE_MAX) cache.delete(cache.keys().next().value);
}

const ET_DATE_FMT = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York' });
const etDate = (unixSec) => ET_DATE_FMT.format(new Date(unixSec * 1000));

async function fetchBars(inst, range) {
  const r = RANGES[range];
  const now = Math.floor(Date.now() / 1000);
  if (inst.kind === 'crypto') {
    return coinbase.candles(inst.symbol, r.gran, now - r.cbBack, now);
  }
  if (!hasAlpaca()) throw new HttpError(503, 'market_data_unavailable');
  const bars = await alpaca.bars(inst.symbol, r.tf, new Date((now - r.back) * 1000).toISOString());
  if (range === '1D' && bars.length) {
    // The last trading day only.
    const last = etDate(bars[bars.length - 1].t);
    return bars.filter((b) => etDate(b.t) === last);
  }
  return bars;
}

async function instrumentFor(req) {
  const { family_id: familyId, symbol } = req.query;
  if (typeof familyId !== 'string' || typeof symbol !== 'string' || symbol.length > 20) {
    throw new HttpError(400, 'invalid_input');
  }
  return callApi(req.userId, 'instrument', { family_id: familyId, symbol }, { readOnly: true });
}

async function barAccess(req) {
  const { family_id: familyId, symbol } = req.query;
  if (typeof familyId !== 'string' || typeof symbol !== 'string' || symbol.length > 20) {
    throw new HttpError(400, 'invalid_input');
  }
  try {
    return await callApi(req.userId, 'instrument_access', { family_id: familyId, symbol }, { readOnly: true });
  } catch (err) {
    // Graceful fallback if migration 0037 hasn't been applied yet.
    if (err?.code === '42883') {
      return callApi(req.userId, 'instrument', { family_id: familyId, symbol }, { readOnly: true });
    }
    throw err;
  }
}

/** Bars for a range (or interval), through the shared cache. */
async function loadBars(inst, range, interval = null) {
  const key = interval ? `${inst.symbol}:i:${interval}` : `${inst.symbol}:${range}`;
  const hit = cached(key);
  if (hit) return hit;
  let pending = inflight.get(key);
  if (!pending) {
    pending = (interval ? fetchIntervalBars(inst, interval) : fetchBars(inst, range))
      .then((fresh) => {
        const secs = interval ? INTERVALS[interval].secs : null;
        const ttl = secs == null ? (range === '1D' ? 60_000 : 3_600_000)
          : secs < 60 ? 2_000 : secs < 3600 ? 15_000 : secs < DAY ? 300_000 : 1_800_000;
        remember(key, fresh, ttl);
        return fresh;
      })
      .finally(() => inflight.delete(key));
    inflight.set(key, pending);
  }
  try {
    return await pending;
  } catch (err) {
    if (err instanceof HttpError) throw err;
    console.error(`bars ${key}: ${err.message}`);
    throw new HttpError(502, 'market_data_unavailable');
  }
}

/** Highest high and lowest low (with when the high was) over bars. */
function extremes(bars) {
  let high = null;
  let low = null;
  let highAt = null;
  for (const b of bars) {
    if (high == null || Number(b.h) > Number(high)) { high = b.h; highAt = b.t; }
    if (low == null || Number(b.l) < Number(low)) low = b.l;
  }
  return { high: high == null ? null : String(high), low: low == null ? null : String(low), highAt };
}

const str = (v) => (v == null || v === '' ? null : String(v));

async function computeStats(inst) {
  const yearBars = loadBars(inst, '1Y').catch(() => []);
  if (inst.kind === 'crypto') {
    const [day, year, all] = await Promise.all([
      coinbase.stats(inst.symbol).catch(() => null),
      yearBars,
      loadBars(inst, 'ALL').catch(() => []),
    ]);
    const y = extremes(year);
    const a = extremes(all);
    const last = Number(day?.last);
    const usd = (v) => (Number.isFinite(Number(v)) && Number.isFinite(last) ? String(Math.round(Number(v) * last)) : null);
    return {
      open: str(day?.open), high: str(day?.high), low: str(day?.low),
      volume: str(day?.volume), volume_usd: usd(day?.volume), volume_30d_usd: usd(day?.volume_30day),
      high_52w: y.high, low_52w: y.low,
      all_time_high: a.high, all_time_high_at: a.highAt ? new Date(a.highAt * 1000).toISOString() : null,
    };
  }
  const [snap, year] = await Promise.all([
    hasAlpaca() ? alpaca.snapshot(inst.symbol).catch(() => null) : null,
    yearBars,
  ]);
  const y = extremes(year);
  return {
    open: str(snap?.day?.o), high: str(snap?.day?.h), low: str(snap?.day?.l),
    high_52w: y.high, low_52w: y.low,
  };
}

export const marketRouter = Router();

marketRouter.get('/market/bars', async (req, res, next) => {
  try {
    const range = typeof req.query.range === 'string' ? req.query.range : '1D';
    if (!Object.hasOwn(RANGES, range)) throw new HttpError(400, 'invalid_input', 'range');
    const interval = typeof req.query.interval === 'string' && req.query.interval ? req.query.interval : null;
    if (interval && !Object.hasOwn(INTERVALS, interval)) throw new HttpError(400, 'invalid_input', 'interval');
    const inst = await barAccess(req);
    if (!inst?.ok) return sendResult(res, inst);
    const bars = await loadBars(inst, range, interval);
    const maxAge = interval
      ? (INTERVALS[interval].secs < 60 ? 1 : INTERVALS[interval].secs < 3600 ? 15 : 60)
      : (range === '1D' ? 30 : 300);
    res.set('Cache-Control', `private, max-age=${maxAge}`);
    res.json({ ok: true, symbol: inst.symbol, range, interval, bars });
  } catch (err) {
    next(err);
  }
});

// GET /api/market/stats?family_id&symbol -> { ok, symbol, kind, stats }
//   Day open/high/low, 52-week range; coins add 24 h and 30 d volume (USD)
//   and the all-time high on Coinbase. Prices are decimal strings, null when
//   the vendor has nothing.
const statsCache = new Map();
marketRouter.get('/market/stats', async (req, res, next) => {
  try {
    const inst = await barAccess(req);
    if (!inst?.ok) return sendResult(res, inst);
    let hit = statsCache.get(inst.symbol);
    if (!hit || hit.expires < Date.now()) {
      // computeStats swallows vendor errors, so a cached promise never rejects.
      hit = { promise: computeStats(inst), expires: Date.now() + 60_000 };
      statsCache.set(inst.symbol, hit);
      if (statsCache.size > CACHE_MAX) statsCache.delete(statsCache.keys().next().value);
    }
    const stats = await hit.promise;
    res.set('Cache-Control', 'private, max-age=30');
    res.json({ ok: true, symbol: inst.symbol, kind: inst.kind, stats });
  } catch (err) {
    next(err);
  }
});

const lastPoll = new Map();
let cachedMarketOpen = { open: false, expires: 0 };

async function isMarketOpen(userId, familyId) {
  const now = Date.now();
  if (now < cachedMarketOpen.expires) return cachedMarketOpen.open;
  const status = await callApi(userId, 'market_status', { family_id: familyId }, { readOnly: true });
  const open = Boolean(status?.market_open);
  cachedMarketOpen = { open, expires: now + 15_000 };
  return open;
}

marketRouter.get('/market/quote', async (req, res, next) => {
  try {
    let inst = await instrumentFor(req);
    if (!inst?.ok) return sendResult(res, inst);
    const stale = !inst.price_time || Date.now() - Date.parse(inst.price_time) > 5_000;
    const now = Date.now();
    if (inst.kind !== 'crypto' && stale && hasAlpaca() && now - (lastPoll.get(inst.symbol) || 0) > 5_000) {
      lastPoll.set(inst.symbol, now);
      if (await isMarketOpen(req.userId, req.query.family_id)) {
        try {
          const t = await alpaca.latestTrade(inst.symbol);
          if (t) {
            await asService((c) => c.query(
              "SELECT service.ingest_trades($1, ARRAY[$2]::numeric[], ARRAY[$3]::timestamptz[], ARRAY[$4]::numeric[], 'rest')",
              [inst.symbol, String(t.price), t.time, t.size == null ? null : String(t.size)]));
            inst = await instrumentFor(req);
          }
        } catch (err) {
          console.error(`quote ${inst.symbol}: ${err.message}`);
        }
      }
      if (lastPoll.size > 5000) lastPoll.clear();
    }
    sendResult(res, inst);
  } catch (err) {
    next(err);
  }
});
