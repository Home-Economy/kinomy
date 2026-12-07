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
