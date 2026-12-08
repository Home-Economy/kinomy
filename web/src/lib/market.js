// Market data on the web: live prices (over the realtime socket), chart bars,
// and formatting. Prices and quantities are decimal strings from the API;
// Number() is used only to display or estimate, never to send back.
import { useEffect, useMemo, useSyncExternalStore } from 'react';
import { api } from './api.js';
import { onPrice, subscribePrices } from './realtime.js';

// symbol -> { price, time, prevClose } (strings)
const quotes = new Map();
const versions = new Map();
const symbolListeners = new Map(); // symbol -> Set<listener>

function notify(symbol) {
  versions.set(symbol, (versions.get(symbol) || 0) + 1);
  const set = symbolListeners.get(symbol);
  if (set) for (const l of set) l();
}

onPrice((m) => {
  const cur = quotes.get(m.symbol);
  const prevClose = m.prev_close ?? cur?.prevClose ?? null;
  if (cur && cur.price === m.price && cur.time === m.time && cur.prevClose === prevClose) return;
  quotes.set(m.symbol, { price: m.price, time: m.time, prevClose });
  notify(m.symbol);
});

/** Records a quote from an API response (instrument, watchlist, search, positions), if newer. */
export function seedQuote(q) {
  if (!q?.symbol || q.price == null) return;
  const cur = quotes.get(q.symbol);
  if (cur && cur.time && q.price_time && Date.parse(cur.time) >= Date.parse(q.price_time)) return;
  const next = { price: q.price, time: q.price_time ?? null, prevClose: q.prev_close ?? cur?.prevClose ?? null };
  if (cur && cur.price === next.price && cur.time === next.time && cur.prevClose === next.prevClose) return;
  quotes.set(q.symbol, next);
  notify(q.symbol);
}

/** Live quotes for several symbols: { [symbol]: {price, time, prevClose} }. */
export function usePrices(familyId, symbols) {
  const key = [...new Set(symbols.filter(Boolean))].sort().join(',');
  useEffect(() => {
    if (!familyId || !key) return undefined;
    return subscribePrices(familyId, key.split(','));
  }, [familyId, key]);

  const subscribe = useMemo(() => (listener) => {
    if (!key) return () => {};
    const list = key.split(',');
    for (const s of list) {
      let set = symbolListeners.get(s);
      if (!set) {
        set = new Set();
        symbolListeners.set(s, set);
      }
      set.add(listener);
    }
    return () => {
      for (const s of list) {
        const set = symbolListeners.get(s);
        if (!set) continue;
        set.delete(listener);
        if (set.size === 0) symbolListeners.delete(s);
      }
    };
  }, [key]);

  const snapshot = useMemo(() => () => {
    if (!key) return '';
    return key.split(',').map((s) => versions.get(s) || 0).join(',');
  }, [key]);

  const sig = useSyncExternalStore(subscribe, snapshot);
  return useMemo(() => {
    const out = {};
    for (const s of key ? key.split(',') : []) if (quotes.has(s)) out[s] = quotes.get(s);
    return out;
  }, [key, sig]); // eslint-disable-line react-hooks/exhaustive-deps
}

/** A live quote for one symbol: {price, time, prevClose} or undefined. */
export function usePrice(familyId, symbol) {
  return usePrices(familyId, symbol ? [symbol] : [])[symbol];
}

// Short-TTL in-memory cache + in-flight deduplication for chart bars so
// switching ranges, tabs, or symbols renders cached charts immediately.
const BARS_CACHE_MAX = 60;
const barsCache = new Map();
const barsInflight = new Map();

function barsTtlMs(range, interval) {
  if (interval === '5s' || interval === '15s') return 2_000;
  if (interval === '1m' || interval === '5m' || interval === '15m') return 15_000;
  if (interval) return 60_000;
  return range === '1D' ? 25_000 : 120_000;
}

export function clearBarsCache() {
  barsCache.clear();
  barsInflight.clear();
}

/** Chart bars [{time (unix s), open, high, low, close, volume}] as numbers, for drawing only. */
export async function fetchBars(familyId, symbol, range, interval = null) {
  const key = `${familyId}|${symbol}|${range}|${interval ?? ''}`;
  const hit = barsCache.get(key);
  if (hit && hit.expires > Date.now()) {
    barsCache.delete(key);
    barsCache.set(key, hit);
    return hit.bars;
  }
  let pending = barsInflight.get(key);
  if (!pending) {
    pending = api.marketBars(familyId, symbol, range, interval)
      .then((res) => {
        const bars = res.bars.map((b) => ({
          time: b.t, open: Number(b.o), high: Number(b.h), low: Number(b.l), close: Number(b.c), volume: Number(b.v ?? 0),
        }));
        barsCache.set(key, { bars, expires: Date.now() + barsTtlMs(range, interval) });
        while (barsCache.size > BARS_CACHE_MAX) barsCache.delete(barsCache.keys().next().value);
        return bars;
      })
      .finally(() => barsInflight.delete(key));
    barsInflight.set(key, pending);
  }
  return pending;
}

const usd2 = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', minimumFractionDigits: 2, maximumFractionDigits: 2 });

/** Plain decimal string without scientific notation, trimmed of trailing zeros. */
export function decimalText(n, places = 8) {
  if (!Number.isFinite(n)) return '';
  const s = n.toFixed(places).replace(/\.?0+$/, '');
  return s === '-0' ? '0' : s || '0';
}

/** "$231.40"; coins under a dollar get more places ("$0.05703"), never scientific notation. */
export function formatPrice(str) {
  if (str == null || str === '') return '—';
  const n = Number(str);
  if (!Number.isFinite(n)) return '—';
  const abs = Math.abs(n);
  if (abs === 0) return '$0.00';
  if (abs >= 1) return usd2.format(n);
  const decimals = Math.min(8, Math.max(2, -Math.floor(Math.log10(abs)) + 3));
  const rounded = Number(abs.toFixed(decimals));
  if (rounded >= 1) return usd2.format(n < 0 ? -rounded : rounded);
  const body = abs.toFixed(decimals).replace(/(\.\d{2,}?)0+$/, '$1');
  return `${n < 0 ? '-' : ''}$${body}`;
}

/** "0.0216076" -> "0.0216076", "4.00000000" -> "4". */
export function formatQty(str) {
  if (str == null || str === '') return '0';
  let text = String(str);
  if (/[eE]/.test(text)) {
    const n = Number(text);
    text = Number.isFinite(n) ? decimalText(n, 8) : '0';
  }
  const [i, f = ''] = text.split('.');
  const frac = f.replace(/0+$/, '');
  return frac ? `${Number(i).toLocaleString('en-US')}.${frac}` : Number(i).toLocaleString('en-US');
}

/** Percent change as a number (display only), or null. */
export function changePct(price, prevClose) {
  const p = Number(price);
  const c = Number(prevClose);
  if (!Number.isFinite(p) || !Number.isFinite(c) || c <= 0) return null;
  return ((p - c) / c) * 100;
}

export const formatPct = (pct) => (pct == null ? '' : `${pct > 0 ? '+' : ''}${pct.toFixed(2)}%`.replace('-', '\u2212'));

/** Tailwind text color for an up/down number. */
export const tone = (n) => (n > 0 ? 'text-gain' : n < 0 ? 'text-loss' : 'text-muted');

/** A quantity the API accepts: digits with up to 8 decimals. */
export const isDecimal = (s, places = 8) => new RegExp(`^\\d{1,12}(\\.\\d{1,${places}})?$`).test(String(s ?? '')) && Number(s) > 0;

/** Keeps a shares/price field to a valid decimal while typing. */
export function sanitizeDecimal(text, places = 8) {
  const t = text.replace(/[^\d.]/g, '');
  const [d, ...rest] = t.split('.');
  const whole = d.replace(/^0+(?=\d)/, '').slice(0, 12);
  return rest.length ? `${whole || '0'}.${rest.join('').slice(0, places)}` : whole;
}

export const RANGES = ['1D', '1W', '1M', '3M', '1Y', '5Y', 'ALL'];

const compact = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', notation: 'compact', maximumFractionDigits: 2 });

/** "$43.7B" for big dollar amounts (a decimal string or number of dollars). */
export function formatCompactUsd(v) {
  const n = Number(v);
  return v == null || !Number.isFinite(n) ? '—' : compact.format(n);
}
