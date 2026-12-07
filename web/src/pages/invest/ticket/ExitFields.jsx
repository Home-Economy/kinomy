// Auto-sell and Loss limit on a buy or short: a price or a % away from the
// entry, with the estimated gain or loss. On a sell or cover, the position's
// current exits with a way to remove them.
import { useState } from 'react';
import { ErrorText } from '../../../components/ui.jsx';
import { rpc } from '../../../lib/api.js';
import { signedMoney } from '../../../lib/money.js';
import { isDecimal, sanitizeDecimal, tone } from '../../../lib/market.js';
import { useTradeAuth } from '../TradeAuth.jsx';
import { priceText } from './useTicket.js';

// Distance from the entry: auto-sell is on the profit side, loss limit on the other.
const DEFAULT_PCT = { tp: 10, sl: 5 };

function ExitRow({ label, kind, on, onToggle, price, onPrice, t }) {
  const [pctDraft, setPctDraft] = useState(null);
  const ref = t.refPrice;
  const up = (kind === 'tp') === (t.side === 'buy'); // does this exit sit above the entry?
  const pct = on && ref > 0 && isDecimal(price) ? Math.abs((Number(price) / ref - 1) * 100) : null;
  const pnl = on && pct != null && t.estQty
    ? Math.round((Number(price) - ref) * t.estQty * 100 * (t.side === 'buy' ? 1 : -1)) : null;

  function toggle() {
    setPctDraft(null);
    if (!on && !isDecimal(price) && ref > 0) onPrice(priceText(ref * (1 + (up ? 1 : -1) * DEFAULT_PCT[kind] / 100)));
    onToggle(!on);
  }

  const pctValue = pctDraft != null ? pctDraft : (pct == null ? '' : String(Number(pct.toFixed(2))));

  return (
    <div className={`rounded-xl px-3 py-2.5 transition ${on ? 'bg-bg/70 ring-1 ring-divider' : ''}`}>
      <button type="button" role="switch" aria-checked={on} onClick={toggle}
        className="flex w-full items-center gap-2.5 text-left text-[14px] font-semibold">
        <span className={`relative h-5 w-8 shrink-0 rounded-full transition ${on ? (kind === 'tp' ? 'bg-gain' : 'bg-loss') : 'bg-surface-2'}`}>
          <span className={`absolute top-0.5 size-4 rounded-full bg-white shadow transition-all ${on ? 'left-3.5' : 'left-0.5'}`} />
        </span>
        <span className="flex-1">{label}</span>
        {pnl != null && <span className={`tabular-nums text-[13px] ${tone(pnl)}`}>{signedMoney(pnl)}</span>}
      </button>
      {on && (
        <div className="mt-2 grid grid-cols-[1fr_88px] gap-1.5">
          <label className="flex h-10 items-center gap-1 rounded-lg bg-surface px-2.5 ring-1 ring-divider focus-within:ring-2 focus-within:ring-accent-text">
            <span className="text-muted">$</span>
            <input inputMode="decimal" aria-label={`${label} price`} value={price ?? ''}
              onChange={(e) => { setPctDraft(null); onPrice(sanitizeDecimal(e.target.value, 8)); }}
              className="w-full bg-transparent text-[15px] font-semibold tabular-nums outline-none" />
          </label>
          <label className="flex h-10 items-center gap-0.5 rounded-lg bg-surface px-2.5 ring-1 ring-divider focus-within:ring-2 focus-within:ring-accent-text">
            <span className="text-muted">{up ? '+' : '−'}</span>
            <input inputMode="decimal" aria-label={`${label} percent away`}
              value={pctValue}
              onFocus={() => setPctDraft(pct == null ? '' : String(Number(pct.toFixed(2))))}
              onBlur={() => setPctDraft(null)}
              onChange={(e) => {
                const raw = sanitizeDecimal(e.target.value, 2);
                setPctDraft(raw);
                if (!raw || raw === '.') return;
                const p = Number(raw);
                if (ref > 0 && Number.isFinite(p) && p > 0 && (up || p < 100)) {
                  onPrice(priceText(ref * (1 + (up ? 1 : -1) * p / 100)));
                }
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

/** The position's exits, shown on Sell and Cover: add, move or remove them. */
export function PositionExits({ familyId, symbol, t, onChanged }) {
  const ex = t.pos?.exits;
  if (t.isEntry || !t.pos) return null;
  // Remount when the server's exits change, so the rows start from them.
  const key = `${symbol}:${ex?.take_profit?.price ?? ''}:${ex?.stop_loss?.price ?? ''}`;
  return <PositionExitsForm key={key} familyId={familyId} symbol={symbol} t={t} ex={ex} onChanged={onChanged} />;
}

function PositionExitsForm({ familyId, symbol, t, ex, onChanged }) {
  const { withAuth } = useTradeAuth();
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [tpOn, setTpOn] = useState(Boolean(ex?.take_profit));
  const [slOn, setSlOn] = useState(Boolean(ex?.stop_loss));
  const [tp, setTp] = useState(ex?.take_profit?.price ?? '');
  const [sl, setSl] = useState(ex?.stop_loss?.price ?? '');
  const long = t.pos.side === 'long';
  const ref = Number(t.lastPrice);
  // ExitRow reads the reference price, direction and size from a ticket-like object.
  const view = { refPrice: ref, side: long ? 'buy' : 'short', estQty: Math.abs(Number(t.pos.quantity)) };

  const nextTp = tpOn && isDecimal(tp) ? tp : null;
  const nextSl = slOn && isDecimal(sl) ? sl : null;
  const changed = nextTp !== (ex?.take_profit?.price ?? null) || nextSl !== (ex?.stop_loss?.price ?? null);
  const wrong = ref > 0 && ((nextTp && (long ? Number(nextTp) <= ref : Number(nextTp) >= ref))
    || (nextSl && (long ? Number(nextSl) >= ref : Number(nextSl) <= ref)));
  const incomplete = (tpOn && !isDecimal(tp)) || (slOn && !isDecimal(sl));

  async function save() {
    setError(null);
    setBusy(true);
    try {
      const r = await withAuth((auth) => rpc('set_position_exits', {
        family_id: familyId, symbol, take_profit_price: nextTp, stop_loss_price: nextSl, ...auth,
      }));
      if (r) onChanged?.();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col gap-1 rounded-xl p-1 ring-1 ring-divider">
      <p className="px-2 pt-1.5 text-[13px] font-medium text-muted">
        {ex?.take_profit || ex?.stop_loss ? 'Watching this position' : 'Protect this position'}
      </p>
      <ExitRow t={view} kind="tp" label="Auto-sell" on={tpOn} onToggle={setTpOn} price={tp} onPrice={setTp} />
      <ExitRow t={view} kind="sl" label="Loss limit" on={slOn} onToggle={setSlOn} price={sl} onPrice={setSl} />
      {wrong && (
        <p className="px-2 text-[13px] text-loss">
          {long ? 'Auto-sell goes above the price and the loss limit below it.' : 'For a short, auto-sell goes below the price and the loss limit above it.'}
        </p>
      )}
      {changed && (
        <button type="button" disabled={busy || wrong || incomplete} onClick={save}
          className="m-1 h-10 rounded-lg bg-surface-2 text-[14px] font-semibold transition hover:bg-accent hover:text-white disabled:opacity-40">
          {busy ? 'Saving…' : nextTp || nextSl ? 'Save exits' : 'Remove exits'}
        </button>
      )}
      <ErrorText error={error} />
    </div>
  );
}
