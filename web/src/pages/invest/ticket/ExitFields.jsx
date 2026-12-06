// Auto-sell and Loss limit on a buy or short: a price or a % away from the
// entry, with the estimated gain or loss. On a sell or cover, the position's
// current exits with a way to remove them.
import { useState } from 'react';
import { X } from 'lucide-react';
import { ErrorText } from '../../../components/ui.jsx';
import { rpc } from '../../../lib/api.js';
import { signedMoney } from '../../../lib/money.js';
import { formatPrice, isDecimal, sanitizeDecimal } from '../../../lib/market.js';
import { useTradeAuth } from '../TradeAuth.jsx';
import { priceText } from './useTicket.js';

// Distance from the entry: auto-sell is on the profit side, loss limit on the other.
const DEFAULT_PCT = { tp: 10, sl: 5 };

function ExitRow({ label, kind, on, onToggle, price, onPrice, t }) {
  const ref = t.refPrice;
  const up = (kind === 'tp') === (t.side === 'buy'); // does this exit sit above the entry?
  const pct = on && ref > 0 && isDecimal(price) ? Math.abs((Number(price) / ref - 1) * 100) : null;
  const pnl = on && pct != null && t.estQty
    ? Math.round((Number(price) - ref) * t.estQty * 100 * (t.side === 'buy' ? 1 : -1)) : null;

  function toggle() {
    if (!on && !isDecimal(price) && ref > 0) onPrice(priceText(ref * (1 + (up ? 1 : -1) * DEFAULT_PCT[kind] / 100)));
    onToggle(!on);
  }

  return (
    <div className={`rounded-xl px-3 py-2.5 transition ${on ? 'bg-bg/70 ring-1 ring-divider' : ''}`}>
      <button type="button" role="switch" aria-checked={on} onClick={toggle}
        className="flex w-full items-center gap-2.5 text-left text-[14px] font-semibold">
        <span className={`relative h-5 w-8 shrink-0 rounded-full transition ${on ? (kind === 'tp' ? 'bg-gain' : 'bg-loss') : 'bg-surface-2'}`}>
          <span className={`absolute top-0.5 size-4 rounded-full bg-white shadow transition-all ${on ? 'left-3.5' : 'left-0.5'}`} />
        </span>
        <span className="flex-1">{label}</span>
        {pnl != null && <span className={`tabular-nums text-[13px] ${kind === 'tp' ? 'text-gain' : 'text-loss'}`}>{signedMoney(pnl)}</span>}
      </button>
      {on && (
        <div className="mt-2 grid grid-cols-[1fr_88px] gap-1.5">
          <label className="flex h-10 items-center gap-1 rounded-lg bg-surface px-2.5 ring-1 ring-divider focus-within:ring-2 focus-within:ring-accent-text">
            <span className="text-muted">$</span>
            <input inputMode="decimal" aria-label={`${label} price`} value={price ?? ''}
              onChange={(e) => onPrice(sanitizeDecimal(e.target.value, 8))}
              className="w-full bg-transparent text-[15px] font-semibold tabular-nums outline-none" />
          </label>
          <label className="flex h-10 items-center gap-0.5 rounded-lg bg-surface px-2.5 ring-1 ring-divider focus-within:ring-2 focus-within:ring-accent-text">
            <span className="text-muted">{up ? '+' : '−'}</span>
            <input inputMode="decimal" aria-label={`${label} percent away`}
              value={pct == null ? '' : String(Number(pct.toFixed(2)))}
              onChange={(e) => {
                const p = Number(sanitizeDecimal(e.target.value, 2));
                if (ref > 0 && Number.isFinite(p)) onPrice(priceText(ref * (1 + (up ? 1 : -1) * p / 100)));
              }}
              className="w-full bg-transparent text-[15px] font-semibold tabular-nums outline-none" />
            <span className="text-muted">%</span>
          </label>
        </div>
      )}
    </div>
  );
}

export function EntryExits({ t }) {
  if (!t.isEntry) return null;
  return (
    <div className="flex flex-col gap-1">
      <ExitRow t={t} kind="tp" label="Auto-sell" on={t.tpOn} onToggle={t.setTpOn} price={t.tp} onPrice={t.setTp} />
      <ExitRow t={t} kind="sl" label="Loss limit" on={t.slOn} onToggle={t.setSlOn} price={t.sl} onPrice={t.setSl} />
      {t.exitError && <p className="px-1 text-[13px] text-loss">{t.exitError}</p>}
      {t.isStock && (t.tpOn || t.slOn) && (
        <p className="px-1 text-[12px] text-muted">Triggers while the market is open. Drag the lines on the chart to adjust.</p>
      )}
    </div>
  );
}

/** The position's live exits, shown on Sell and Cover. */
export function PositionExits({ familyId, symbol, t, onChanged }) {
  const { withAuth } = useTradeAuth();
  const [error, setError] = useState(null);
  const ex = t.pos?.exits;
  if (t.isEntry || !ex || (!ex.take_profit && !ex.stop_loss)) return null;

  async function remove(role) {
    setError(null);
    try {
      await withAuth((auth) => rpc('set_position_exits', {
        family_id: familyId, symbol, ...auth,
        take_profit_price: role === 'take_profit' ? null : ex.take_profit?.price ?? null,
        stop_loss_price: role === 'stop_loss' ? null : ex.stop_loss?.price ?? null,
      }));
      onChanged?.();
    } catch (err) {
      setError(err);
    }
  }

  const rows = [['take_profit', 'Auto-sell', 'text-gain'], ['stop_loss', 'Loss limit', 'text-loss']].filter(([r]) => ex[r]);
  return (
    <div className="rounded-xl bg-bg/70 p-3 ring-1 ring-divider">
      <p className="mb-1 text-[13px] font-medium text-muted">Watching this position</p>
      {rows.map(([role, label, color]) => (
        <div key={role} className="flex items-center gap-2 py-1 text-[14px]">
          <span className={`flex-1 font-semibold ${color}`}>{label}</span>
          <span className="tabular-nums">{formatPrice(ex[role].price)}</span>
          <button type="button" aria-label={`Remove ${label.toLowerCase()}`} onClick={() => remove(role)}
            className="grid size-7 place-items-center rounded-full text-muted hover:bg-surface-2 hover:text-ink">
            <X className="size-3.5" />
          </button>
        </div>
      ))}
      <ErrorText error={error} />
    </div>
  );
}
