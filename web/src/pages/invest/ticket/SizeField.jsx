// How much to trade: dollars or shares, or a share of what's available
// (25 / 50 / 75 % or Max), which the server sizes when the order goes in.
import { formatMoney, sanitizeAmount } from '../../../lib/money.js';
import { decimalText, formatQty, sanitizeDecimal } from '../../../lib/market.js';
import { PCTS } from './useTicket.js';

const shown = (n, whole) => (n == null ? '' : whole ? String(Math.floor(n)) : decimalText(n, 8));

export default function SizeField({ t }) {
  const shares = t.unit === 'shares';
  const unitName = t.isStock ? 'shares' : 'coins';
  const value = t.sizePct
    ? (shares ? shown(t.estQty, t.wholeOnly) : t.estCents != null ? (t.estCents / 100).toFixed(2) : '')
    : (shares ? t.qty : t.amount);
  const maxText = t.max == null ? null
    : t.max.amount_cents != null ? formatMoney(t.max.amount_cents)
      : `${formatQty(t.max.quantity)} ${unitName}`;

  function onChange(text) {
    t.setSizePct(null);
    if (shares) t.setQty(t.wholeOnly ? sanitizeDecimal(text, 0).replace('.', '') : sanitizeDecimal(text, 8));
    else t.setAmount(sanitizeAmount(text));
  }

  return (
    <div>
      <div className="mb-1.5 flex items-baseline justify-between text-[13px]">
        <label htmlFor="ticket-size" className="font-medium text-muted">{shares ? (t.isStock ? 'Shares' : 'Coins') : 'Amount'}</label>
        {maxText && <span className="tabular-nums text-muted">Up to {maxText}</span>}
      </div>
      <div className={`flex h-12 items-center gap-1 rounded-xl bg-bg/70 px-3 ring-1 transition focus-within:ring-2 focus-within:ring-accent-text ${t.sizePct ? 'ring-accent-text/60' : 'ring-divider'}`}>
        {!shares && <span className="text-[17px] text-muted">$</span>}
        <input id="ticket-size" inputMode="decimal" autoComplete="off" placeholder={shares ? '0' : '0.00'}
          value={value} onChange={(e) => onChange(e.target.value)}
          className="min-w-0 flex-1 bg-transparent text-[17px] font-semibold tabular-nums outline-none placeholder:text-muted/60" />
        {t.dollarsOk && (
          <button type="button" onClick={() => t.setUnit(shares ? 'dollars' : 'shares')}
            className="rounded-lg px-2 py-1 text-[12px] font-semibold text-muted transition hover:bg-surface-2 hover:text-ink"
            title={`Enter ${shares ? 'dollars' : unitName} instead`}>
            {shares ? unitName[0].toUpperCase() + unitName.slice(1) : 'USD'}
          </button>
        )}
      </div>
      <div className="mt-2 grid grid-cols-4 gap-1.5" role="group" aria-label="Size">
        {PCTS.map((p) => {
          const on = t.sizePct === p;
          return (
            <button key={p} type="button" aria-pressed={on} disabled={t.max == null}
              onClick={() => t.setSizePct(on ? null : p)}
              className={`h-8 rounded-lg text-[13px] font-semibold tabular-nums transition active:scale-[0.97] disabled:opacity-35 ${on ? 'bg-accent text-white' : 'bg-surface-2/70 text-muted hover:bg-surface-2 hover:text-ink'}`}>
              {p === 100 ? 'Max' : `${p}%`}
            </button>
          );
        })}
      </div>
      {t.wholeOnly && shares && <p className="mt-1.5 text-[12px] text-muted">Whole {unitName} only.</p>}
      {t.sizeHint && <p className="mt-1.5 text-[12px] text-caramel">{t.sizeHint}</p>}
    </div>
  );
}
