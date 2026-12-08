// Money is integer cents everywhere. This only formats and parses it.
const usd = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' });

// A true minus sign (U+2212): as wide as "+", so signed columns line up.
export const MINUS = '\u2212';

export const formatMoney = (cents) => usd.format((cents ?? 0) / 100).replace('-', MINUS);

/** "+$18.00" / "−$2.00" */
export const signedMoney = (cents) => (cents > 0 ? '+' : cents < 0 ? MINUS : '') + formatMoney(Math.abs(cents));

/** "5.00%" from basis points. */
export const formatRate = (bps) => `${(bps / 100).toFixed(2)}%`;

/** Parses "12.5" into 1250 without floating point. Returns null if it isn't an amount. */
export function parseCents(text) {
  const t = String(text ?? '').replace(/[$,\s]/g, '');
  if (!/^\d{0,7}(\.\d{0,2})?$/.test(t) || t === '' || t === '.') return null;
  const [dollars, fraction = ''] = t.split('.');
  return Number(dollars || 0) * 100 + Number((fraction + '00').slice(0, 2));
}

/** Keeps a text field to a valid amount while typing. */
export function sanitizeAmount(text) {
  const t = text.replace(/[^\d.]/g, '');
  const [d, ...rest] = t.split('.');
  const dollars = d.replace(/^0+(?=\d)/, '').slice(0, 7);
  return rest.length ? `${dollars || '0'}.${rest.join('').slice(0, 2)}` : dollars;
}

export const centsToInput = (cents) => (cents == null ? '' : (cents / 100).toFixed(2).replace(/\.00$/, ''));
