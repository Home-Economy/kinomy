// Display helpers shared by the trading pages (estimates only; the server's
// numbers are the record).
import { formatMoney } from '../../lib/money.js';
import { formatPrice, formatQty } from '../../lib/market.js';

/** Value and gain (cents) of a position at a live price. Display only. */
export function liveValue(p, price) {
  const px = Number(price ?? p.price);
  const qty = Number(p.quantity);
  if (!Number.isFinite(px)) return { value: p.value_cents, gain: p.gain_cents };
  if (qty > 0) {
    const value = Math.floor(qty * px * 100);
    return { value, gain: value - p.cost_basis_cents };
  }
  const cost = Math.ceil(Math.abs(qty) * px * 100);
  const gain = p.entry_value_cents - cost;
  return { value: Math.max(p.margin_cents + gain, 0), gain };
}

/**
 * A position's change today (cents) at a live price. Shares held since before
 * today move from the previous close; shares opened today move from what was
 * paid (or received) for them. Display only.
 */
export function dayChange(p, price, prevClose) {
  const px = Number(price ?? p.price);
  if (!Number.isFinite(px) || p.day_new_quantity == null) return p.day_change_cents;
  const prev = prevClose == null ? NaN : Number(prevClose);
  const base = Number(p.day_base_quantity);
  const fresh = Number(p.day_new_quantity);
  // No previous close yet (a coin's first day) is no change, not a move from 0.
  const move = prev > 0 ? Math.round((px - prev) * base * 100) : 0;
  return Number(p.quantity) > 0
    ? move + Math.floor(fresh * px * 100) - p.day_new_cents
    : -move + p.day_new_cents - Math.ceil(fresh * px * 100);
}

export function orderSize(o) {
  if (o.amount_cents != null) return formatMoney(o.amount_cents);
  return o.kind === 'crypto' ? formatQty(o.quantity) : `${formatQty(o.quantity)} sh`;
}

export function orderPriceText(o) {
  if (o.status === 'filled') return `@ ${formatPrice(o.fill_price)}`;
  if (o.type === 'limit') return `limit ${formatPrice(o.limit_price)}`;
  if (o.type === 'stop') return `stop ${formatPrice(o.stop_price)}`;
  return 'market';
}


export const bpsText = (bps) => (bps == null ? '—' : `${bps > 0 ? '+' : ''}${(bps / 100).toFixed(2)}%`);
