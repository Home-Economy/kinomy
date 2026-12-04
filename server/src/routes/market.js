// Market data for the charts and for symbols without a live stream slot.
//
// GET /api/market/bars?family_id&symbol&range   -> { ok, bars: [{t, o, h, l, c, v}] }
//   t is unix seconds; prices and volume are decimal strings. Proxies Alpaca
//   (IEX) bars or Coinbase candles, cached in memory.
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

// Small LRU: Map keeps insertion order; re-insert on hit.
const CACHE_MAX = 500;
const cache = new Map();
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

const etDate = (unixSec) =>
  new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York' }).format(new Date(unixSec * 1000));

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
  return callApi(req.userId, 'instrument', { family_id: familyId, symbol });
}

export const marketRouter = Router();

marketRouter.get('/market/bars', async (req, res, next) => {
  try {
    const range = typeof req.query.range === 'string' ? req.query.range : '1D';
    if (!Object.hasOwn(RANGES, range)) throw new HttpError(400, 'invalid_input', 'range');
    const inst = await instrumentFor(req);
    if (!inst?.ok) return sendResult(res, inst);
    const key = `${inst.symbol}:${range}`;
    let bars = cached(key);
    if (!bars) {
      try {
        bars = await fetchBars(inst, range);
      } catch (err) {
        if (err instanceof HttpError) throw err;
        console.error(`bars ${key}: ${err.message}`);
        throw new HttpError(502, 'market_data_unavailable');
      }
      remember(key, bars, range === '1D' ? 60_000 : 3_600_000);
    }
    res.set('Cache-Control', 'private, max-age=30');
    res.json({ ok: true, symbol: inst.symbol, range, bars });
  } catch (err) {
    next(err);
  }
});

const lastPoll = new Map();

marketRouter.get('/market/quote', async (req, res, next) => {
  try {
    let inst = await instrumentFor(req);
    if (!inst?.ok) return sendResult(res, inst);
    const stale = !inst.price_time || Date.now() - Date.parse(inst.price_time) > 5_000;
    const now = Date.now();
    if (inst.kind !== 'crypto' && stale && hasAlpaca() && now - (lastPoll.get(inst.symbol) || 0) > 5_000) {
      lastPoll.set(inst.symbol, now);
      const status = await callApi(req.userId, 'market_status', { family_id: req.query.family_id });
      if (status?.market_open) {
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
