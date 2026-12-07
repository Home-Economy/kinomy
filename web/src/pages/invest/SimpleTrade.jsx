// The Simple-mode Buy / Sell sheet: type an amount on a big keypad (or pick
// a quick amount), confirm with the PIN, done. Always a market order; stocks
// that only trade whole shares get a share stepper instead of dollars.
import { useEffect, useMemo, useState } from 'react';
import { CircleCheck, Clock, Delete, Minus, Plus } from 'lucide-react';
import { Button, ErrorText, Modal, Spinner } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { formatPrice, formatQty, seedQuote, usePrice } from '../../lib/market.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

const KEYS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '00', '0', 'del'];
const QUICK = [500, 1000, 2500];

export default function SimpleTrade({ familyId, symbol, side, portfolio, onClose, onPlaced }) {
  const { version } = useFamily();
  const askPin = usePin();
  const live = usePrice(familyId, symbol);
  const [inst, setInst] = useState(null);
  const [loadError, setLoadError] = useState(null);
  const [cents, setCents] = useState(0);
  const [shares, setShares] = useState(1);
  const [all, setAll] = useState(false);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [placed, setPlaced] = useState(null);
  const [latest, setLatest] = useState(null);

  useEffect(() => {
    let alive = true;
    rpc('instrument', { family_id: familyId, symbol })
      .then((r) => { if (alive) { seedQuote(r); setInst(r); } })
      .catch((err) => { if (alive) setLoadError(err); });
    return () => { alive = false; };
  }, [familyId, symbol]);

  // Follow the placed order until it fills (realtime bumps version).
  const placedId = placed?.id;
  useEffect(() => {
    if (!placedId) return undefined;
    let alive = true;
    rpc('orders', { family_id: familyId, kid_id: null, status: null, before_seq: null, limit: 20 })
      .then((r) => { const o = r.orders.find((x) => x.id === placedId); if (alive && o) setLatest(o); })
      .catch(() => {});
    return () => { alive = false; };
  }, [familyId, placedId, version]);

  const pos = inst?.position;
  const ownedQty = pos?.side === 'long' ? pos.quantity : null;
  const wholeOnly = inst?.fractionable === false;
  const price = Number(live?.price ?? inst?.price);
  const room = Math.max(portfolio.cap_cents - portfolio.invested_cents, 0);
  const capped = side === 'buy' && room < portfolio.buying_power_cents;
  const max = side === 'buy' ? Math.min(portfolio.buying_power_cents, room) : (pos?.value_cents ?? 0);
  const maxShares = side === 'buy'
    ? (Number.isFinite(price) && price > 0 ? Math.floor(max / 100 / price) : 0)
    : Math.floor(Number(ownedQty ?? 0));

  const form = useMemo(() => {
    const base = { family_id: familyId, symbol, side, type: 'market', limit_price: null, stop_price: null };
    if (side === 'sell' && all) return { ...base, amount_cents: null, quantity: ownedQty };
    if (wholeOnly) return { ...base, amount_cents: null, quantity: String(shares) };
    return { ...base, amount_cents: cents, quantity: null };
  }, [familyId, symbol, side, all, ownedQty, wholeOnly, shares, cents]);
  const formKey = JSON.stringify(form);
  const idempotencyKey = useMemo(() => newIdempotencyKey(), [formKey]); // eslint-disable-line react-hooks/exhaustive-deps

  const estimate = all ? pos?.value_cents
    : wholeOnly ? (Number.isFinite(price) ? Math.round(shares * price * 100) : null)
    : cents;
  const tooMuch = !all && estimate != null && estimate > max;
  const valid = inst && inst.tradable !== false && (all || (wholeOnly ? shares >= 1 : cents >= 100)) && !tooMuch;
  const tradingOff = side === 'buy' && !portfolio.controls.trading_enabled;

  const press = (k) => {
    setAll(false);
    setError(null);
    if (k === 'del') return setCents((c) => Math.floor(c / 10));
    setCents((c) => { const next = Number(String(c) + k); return next <= 10_000_000 ? next : c; });
  };

  async function submit() {
    setError(null);
    setBusy(true);
    try {
      const r = await askPin((pin) => rpc('place_order', { ...form, pin, idempotency_key: idempotencyKey }),
        { title: 'Confirm', subtitle: `${side === 'buy' ? 'Buy' : 'Sell'} ${symbol}` });
      if (r) {
        setPlaced(r.order);
        onPlaced?.(r.order);
      }
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  const verb = side === 'buy' ? 'Buy' : 'Sell';
  const order = placed && (latest?.id === placed.id ? latest : placed);

  return (
    <Modal open onClose={onClose} title={order ? (order.status === 'filled' ? 'Done' : order.status === 'canceled' ? 'Not filled' : 'On its way') : `${verb} ${symbol}`}>
      {!inst ? (
        <div className="grid place-items-center py-10">{loadError ? <ErrorText error={loadError} /> : <Spinner />}</div>
      ) : order ? (
        <Result order={order} onClose={onClose} />
      ) : (
        <div className="flex flex-col gap-4">
          <div className="text-center">
            {wholeOnly && !all ? (
              <div className="flex items-center justify-center gap-5 py-3">
                <StepButton label="One fewer" disabled={shares <= 1} onClick={() => setShares((s) => s - 1)}><Minus className="size-5" /></StepButton>
                <p className="display text-[56px] tabular-nums">{shares}<span className="ml-2 text-[22px] text-muted">share{shares === 1 ? '' : 's'}</span></p>
                <StepButton label="One more" disabled={shares >= Math.max(maxShares, 1)} onClick={() => setShares((s) => s + 1)}><Plus className="size-5" /></StepButton>
              </div>
            ) : (
              <p className={`display text-[60px] tabular-nums transition-colors ${tooMuch ? 'text-loss' : cents || all ? 'text-ink' : 'text-muted'}`} aria-live="polite">
                {formatMoney(estimate ?? 0)}
              </p>
            )}
            <p className="text-[14px] text-muted">
              {tooMuch ? (side === 'buy' ? `You can invest up to ${formatMoney(max)}${capped ? ' (your family\'s limit)' : ''}.` : `You have ${formatMoney(max)} to sell.`)
                : side === 'buy' ? `${formatMoney(max)} ${capped ? 'left under your limit' : 'available'} · ${symbol} ${formatPrice(live?.price ?? inst.price)}`
                : `You own ${formatQty(ownedQty)} · worth ${formatMoney(max)}`}
            </p>
          </div>

          <div className="flex flex-wrap justify-center gap-2">
            {!wholeOnly && QUICK.map((q) => (
              <Chip key={q} active={!all && cents === q} onClick={() => { setAll(false); setCents(q); }}>{formatMoney(q).replace('.00', '')}</Chip>
            ))}
            {side === 'sell' && ownedQty && <Chip active={all} onClick={() => setAll(true)}>Sell all</Chip>}
            {side === 'buy' && !wholeOnly && max >= 100 && <Chip active={!all && cents === max} onClick={() => setCents(max)}>Max</Chip>}
          </div>

          {!wholeOnly && (
            <div className="grid grid-cols-3 gap-2">
              {KEYS.map((k) => (
                <button key={k} type="button" onClick={() => press(k)} aria-label={k === 'del' ? 'Delete' : k}
                  className="grid h-14 place-items-center rounded-tile text-[24px] font-semibold transition hover:bg-surface-2 active:scale-95">
                  {k === 'del' ? <Delete className="size-6" /> : k}
                </button>
              ))}
            </div>
          )}

          {inst.tradable === false && <p className="text-center text-[14px] text-caramel">{symbol} can&apos;t be traded right now.</p>}
          {tradingOff && <p className="text-center text-[14px] text-caramel">Trading is turned off for now.</p>}
          {inst.kind !== 'crypto' && <p className="text-center text-[13px] text-muted">Stock orders go through when the market is open.</p>}
          <ErrorText error={error} className="text-center" />
          <Button busy={busy} disabled={!valid || tradingOff} onClick={submit}>
            {all ? `Sell all ${symbol}` : `${verb} ${estimate ? formatMoney(estimate) : ''} of ${symbol}`.replace('  ', ' ')}
          </Button>
        </div>
      )}
    </Modal>
  );
}

function Result({ order, onClose }) {
  const filled = order.status === 'filled';
  const pnl = order.pnl_cents;
  return (
    <div className="flex flex-col items-center gap-3 py-4 text-center animate-rise">
      {filled ? <CircleCheck className="size-14 text-gain" /> : <Clock className="size-14 text-accent-text" />}
      <p className="text-[18px] font-semibold">
        {filled
          ? `${order.side === 'buy' ? 'You bought' : 'You sold'} ${formatMoney(order.fill_cents)} of ${order.symbol}`
          : order.status === 'canceled' ? `Your order for ${order.symbol} was canceled.` : `Your ${order.side === 'buy' ? 'buy' : 'sale'} of ${order.symbol} is going through…`}
      </p>
      {filled && pnl != null && (
        <p className={`text-[16px] font-semibold ${pnl >= 0 ? 'text-gain' : 'text-loss'}`}>
          {pnl >= 0 ? `You made ${signedMoney(pnl)} on this one` : `You lost ${formatMoney(-pnl)} on this one`}
        </p>
      )}
      <Button variant="secondary" className="mt-2 w-full" onClick={onClose}>Close</Button>
    </div>
  );
}

function Chip({ active, onClick, children }) {
  return (
    <button type="button" onClick={onClick} aria-pressed={active}
      className={`h-9 rounded-full px-4 text-[14px] font-semibold transition ${active ? 'bg-accent text-white' : 'bg-surface-2 text-ink hover:bg-surface-3'}`}>
      {children}
    </button>
  );
}

function StepButton({ label, onClick, disabled, children }) {
  return (
    <button type="button" aria-label={label} onClick={onClick} disabled={disabled}
      className="grid size-12 place-items-center rounded-full bg-surface-2 transition hover:bg-surface-3 disabled:opacity-40">
      {children}
    </button>
  );
}
