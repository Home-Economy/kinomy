// Market data on the web: live prices (over the realtime socket), chart bars,
// and formatting. Prices and quantities are decimal strings from the API;
// Number() is used only to display or estimate, never to send back.
import { useEffect, useMemo, useSyncExternalStore } from 'react';
import { api } from './api.js';
import { onPrice, subscribePrices } from './realtime.js';

// symbol -> { price, time, prevClose } (strings)
const quotes = new Map();
const listeners = new Set();
let version = 0;

function emit() {
  version += 1;
  for (const l of listeners) l();
}

onPrice((m) => {
  quotes.set(m.symbol, { price: m.price, time: m.time, prevClose: m.prev_close ?? quotes.get(m.symbol)?.prevClose ?? null });
  emit();
});

/** Records a quote from an API response (instrument, watchlist, search, positions), if newer. */
export function seedQuote(q) {
  if (!q?.symbol || q.price == null) return;
  const cur = quotes.get(q.symbol);
  if (cur && cur.time && q.price_time && Date.parse(cur.time) >= Date.parse(q.price_time)) return;
  quotes.set(q.symbol, { price: q.price, time: q.price_time ?? null, prevClose: q.prev_close ?? cur?.prevClose ?? null });
  emit();
}

const subscribe = (l) => { listeners.add(l); return () => listeners.delete(l); };
const snapshot = () => version;

/** Live quotes for several symbols: { [symbol]: {price, time, prevClose} }. */
export function usePrices(familyId, symbols) {
  const key = [...new Set(symbols.filter(Boolean))].sort().join(',');
  useEffect(() => {
    if (!familyId || !key) return undefined;
    return subscribePrices(familyId, key.split(','));
  }, [familyId, key]);
  const v = useSyncExternalStore(subscribe, snapshot);
  return useMemo(() => {
    const out = {};
    for (const s of key ? key.split(',') : []) if (quotes.has(s)) out[s] = quotes.get(s);
    return out;
  }, [key, v]); // eslint-disable-line react-hooks/exhaustive-deps
}

/** A live quote for one symbol: {price, time, prevClose} or undefined. */
export function usePrice(familyId, symbol) {
  return usePrices(familyId, symbol ? [symbol] : [])[symbol];
}

/** Chart bars [{time (unix s), open, high, low, close, volume}] as numbers, for drawing only. */
export async function fetchBars(familyId, symbol, range, interval = null) {
  const res = await api.marketBars(familyId, symbol, range, interval);
  return res.bars.map((b) => ({
    time: b.t, open: Number(b.o), high: Number(b.h), low: Number(b.l), close: Number(b.c), volume: Number(b.v ?? 0),
  }));
}

const usd2 = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', minimumFractionDigits: 2, maximumFractionDigits: 2 });

/** "$231.40"; coins under a dollar get more places ("$0.05703"). */
export function formatPrice(str) {
  if (str == null || str === '') return '—';
  const n = Number(str);
  if (!Number.isFinite(n)) return '—';
  if (Math.abs(n) >= 1) return usd2.format(n);
  return `$${n.toPrecision(4).replace(/0+$/, '').replace(/\.$/, '')}`;
}

/** "0.0216076" -> "0.0216076", "4.00000000" -> "4". */
export function formatQty(str) {
  if (str == null || str === '') return '0';
  const [i, f = ''] = String(str).split('.');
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
