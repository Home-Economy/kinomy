// The order ticket: side, type, size (with Max), exits, an estimate and one
// button. No review step: the button places the order (the first trade in
// 15 minutes asks for the PIN). The result shows below as it fills.
import RollingNumber from '../../../components/RollingNumber.jsx';
import { useEffect, useRef, useState } from 'react';
import { ErrorText, Spinner } from '../../../components/ui.jsx';
import { rpc } from '../../../lib/api.js';
import { formatMoney } from '../../../lib/money.js';
import { changePct, decimalText, formatPct, formatPrice, formatQty, sanitizeDecimal, tone } from '../../../lib/market.js';
import { useFamily } from '../../../state/FamilyProvider.jsx';
import { UnlockChip, useTradeAuth } from '../TradeAuth.jsx';
import { EntryExits, PositionExits } from './ExitFields.jsx';
import FilledCard from './FilledCard.jsx';
import SizeField from './SizeField.jsx';
import { SIDE_LABEL, useTicket } from './useTicket.js';

const BUYISH = { buy: true, cover: true, sell: false, short: false };
const TYPES = [['market', 'Market'], ['limit', 'Limit'], ['stop', 'Stop']];

function buttonSize(t) {
  if (t.sizePct) return t.sizePct === 100 ? 'Max' : `${t.sizePct}%`;
  if (t.unit === 'dollars') return t.estCents ? formatMoney(t.estCents) : '';
  return t.qty ? `${formatQty(t.qty)} ${t.isStock ? 'sh' : ''}`.trim() : '';
}

export default function OrderTicket({ familyId, symbol, portfolio, refreshKey = 0, onPlaced }) {
  const { version } = useFamily();
  const { withAuth } = useTradeAuth();
  const t = useTicket({ familyId, symbol, portfolio, refreshKey });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  const [placed, setPlaced] = useState(null);
  const [latest, setLatest] = useState(null);
  const onPlacedRef = useRef(onPlaced);
  useEffect(() => { onPlacedRef.current = onPlaced; }, [onPlaced]);

  const shownOrder = placed && (latest?.id === placed.id ? latest : placed);

  // The placed order as it is now: fills and cancels arrive as realtime events,
  // with a short fallback poll while a market order is filling so it never gets stuck.
  const placedId = placed?.id;
  const waitingFill = shownOrder?.status === 'open' && shownOrder?.type === 'market';
  useEffect(() => {
    if (!placedId) return undefined;
    let alive = true;
    const fetchOrder = () => rpc('orders', { family_id: familyId, kid_id: null, status: null, before_seq: null, limit: 20 })
      .then((r) => {
        const o = r.orders.find((x) => x.id === placedId);
        if (!alive || !o) return;
        setLatest((prev) => {
          if (prev?.status === 'open' && o.status !== 'open') onPlacedRef.current?.(o);
          else if (!prev && o.status !== 'open') onPlacedRef.current?.(o);
          return o;
        });
      })
      .catch(() => {});
    fetchOrder();
    if (!waitingFill) return () => { alive = false; };
    const timer = setInterval(fetchOrder, 1500);
    return () => { alive = false; clearInterval(timer); };
  }, [familyId, placedId, version, waitingFill]);

  const [lastSymbol, setLastSymbol] = useState(symbol);
  if (symbol !== lastSymbol) {
    setLastSymbol(symbol);
    setPlaced(null);
    setLatest(null);
    setError(null);
  }

  async function submit(e) {
    e.preventDefault();
    if (!t.valid || busy) return;
    setError(null);
    setBusy(true);
    try {
      const r = await withAuth((auth) => rpc('place_order', { ...t.body, ...auth, idempotency_key: t.idempotencyKey }),
        { subtitle: `Your PIN unlocks trading for 15 minutes, then this order goes in.` });
      if (r) {
        setPlaced(r.order);
        t.reset();
        onPlaced?.(r.order);
      }
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  async function cancel(o) {
    try {
      await rpc('cancel_order', { family_id: familyId, order_id: o.id });
      onPlaced?.(o);
    } catch (err) {
      setError(err);
    }
  }

  if (!t.inst) {
    return <div className="grid place-items-center p-6">{t.loadError ? <ErrorText error={t.loadError} /> : <Spinner />}</div>;
  }

  const pct = changePct(t.lastPrice, t.inst.prev_close);
  const buyish = BUYISH[t.side];
  const label = `${SIDE_LABEL[t.side]} ${symbol} ${buttonSize(t)}`.trim();
  const capLeft = Math.max((portfolio.cap_cents ?? 0) - (portfolio.invested_cents ?? 0), 0);
  const showCapLeft = t.isEntry && capLeft < portfolio.buying_power_cents;

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <div className="flex items-start gap-3">
        <div className="min-w-0 flex-1">
          <p className="text-[20px] font-bold leading-tight">{symbol}</p>
          <p className="truncate text-[13px] text-muted">{t.inst.name}</p>
        </div>
        <UnlockChip />
      </div>
      <div className="-mt-2 flex items-baseline gap-2">
        <span className="text-[26px] font-semibold tabular-nums tracking-tight"><RollingNumber value={Number(t.lastPrice)} format={formatPrice} pulse /></span>
        <span className={`text-[14px] font-semibold tabular-nums ${tone(pct)}`}>{formatPct(pct)}</span>
      </div>
      {t.pos && (
        <p className="-mt-3 text-[13px] text-muted">
          {t.pos.side === 'short' ? 'Short' : 'You own'} {formatQty(t.pos.quantity.replace('-', ''))} for {formatMoney(t.pos.value_cents)}
        </p>
      )}

      <div role="radiogroup" aria-label="Side" className="grid auto-cols-fr grid-flow-col gap-1 rounded-xl bg-bg/70 p-1">
        {t.sides.map((s) => {
          const on = t.side === s;
          const color = BUYISH[s] ? 'bg-gain text-bg' : 'bg-loss text-bg';
          return (
            <button key={s} type="button" role="radio" aria-checked={on} onClick={() => { t.setSide(s); setPlaced(null); }}
              className={`h-10 rounded-lg text-[15px] font-bold transition ${on ? color : 'text-muted hover:text-ink'}`}>
              {SIDE_LABEL[s]}
            </button>
          );
        })}
      </div>

      <div role="radiogroup" aria-label="Order type" className="flex gap-4 border-b border-divider">
        {TYPES.map(([v, text]) => (
          <button key={v} type="button" role="radio" aria-checked={t.type === v} onClick={() => t.setType(v)}
            className={`-mb-px border-b-2 pb-2 text-[14px] font-semibold transition ${t.type === v ? 'border-ink text-ink' : 'border-transparent text-muted hover:text-ink'}`}>
            {text}
          </button>
        ))}
      </div>

      {t.type !== 'market' && (
        <div>
          <label htmlFor="ticket-price" className="mb-1.5 block text-[13px] font-medium text-muted">
            {t.type === 'limit' ? (buyish ? 'Buy at or below' : 'Sell at or above') : (buyish ? 'Start buying at or above' : 'Start selling at or below')}
          </label>
          <div className="flex h-12 items-center gap-1 rounded-xl bg-bg/70 px-3 ring-1 ring-divider focus-within:ring-2 focus-within:ring-accent-text">
            <span className="text-[17px] text-muted">$</span>
            <input id="ticket-price" inputMode="decimal" autoComplete="off" value={t.entry ?? ''} placeholder={t.lastPrice ?? '0.00'}
              onChange={(e) => t.setEntry(sanitizeDecimal(e.target.value, 8))}
              className="min-w-0 flex-1 bg-transparent text-[17px] font-semibold tabular-nums outline-none placeholder:text-muted/60" />
          </div>
        </div>
      )}

      <SizeField t={t} />
      <EntryExits t={t} />
      <PositionExits familyId={familyId} symbol={symbol} t={t} onChanged={() => onPlaced?.(null)} />

      <dl className="grid grid-cols-[1fr_auto] gap-y-1 text-[14px]">
        <dt className="text-muted">{t.side === 'sell' || t.side === 'short' ? 'You get about' : 'You pay about'}</dt>
        <dd className="text-right font-semibold tabular-nums">{t.estCents != null ? formatMoney(t.estCents) : '—'}</dd>
        {t.estQty != null && t.unit === 'dollars' && (
          <>
            <dt className="text-muted">{t.isStock ? 'Shares' : 'Coins'}</dt>
            <dd className="text-right tabular-nums">{formatQty(decimalText(t.estQty, 8))}</dd>
          </>
        )}
        {t.side === 'short' && (
          <>
            <dt className="text-muted">Held as margin</dt>
            <dd className="text-right tabular-nums">{t.estCents != null ? formatMoney(Math.ceil(t.estCents / 2)) : '—'}</dd>
          </>
        )}
        <dt className="text-muted">Buying power</dt>
        <dd className="text-right tabular-nums">{formatMoney(portfolio.buying_power_cents)}</dd>
        {showCapLeft && (
          <>
            <dt className="text-muted">Investing limit left</dt>
            <dd className="text-right tabular-nums">{formatMoney(capLeft)}</dd>
          </>
        )}
      </dl>

      {t.replacesExits && (
        <p className="rounded-lg bg-caramel/12 px-3 py-2 text-[13px] text-caramel">
          This replaces your current
          {t.replacesExits.stop_loss && ` loss limit ${formatPrice(t.replacesExits.stop_loss.price)}`}
          {t.replacesExits.stop_loss && t.replacesExits.take_profit && ' and'}
          {t.replacesExits.take_profit && ` auto-sell ${formatPrice(t.replacesExits.take_profit.price)}`}.
        </p>
      )}
      {t.tradingOff && <p className="text-[13px] text-muted">Trading is turned off for you. You can still sell and cover.</p>}

      <button type="submit" disabled={!t.valid || busy}
        className={`relative h-[52px] overflow-hidden rounded-xl text-[16px] font-bold tabular-nums transition active:scale-[0.985] disabled:opacity-40 ${buyish ? 'bg-gain text-bg hover:brightness-110' : 'bg-loss text-bg hover:brightness-110'}`}>
        {busy ? 'Placing…' : label}
      </button>
      {t.isStock && t.type === 'market' && <p className="-mt-2 text-center text-[12px] text-muted">Stock orders fill while the market is open.</p>}
      <ErrorText error={error} />

      <FilledCard order={shownOrder} exits={t.pos?.exits} onCancel={cancel} onDismiss={() => setPlaced(null)} />
    </form>
  );
}
