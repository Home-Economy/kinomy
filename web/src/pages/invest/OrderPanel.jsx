// Order entry for one symbol: side, size (dollars or shares), type and price,
// an estimate, then Review -> PIN -> place_order. The idempotency key belongs
// to the reviewed order, so a retry of the same review can't place it twice.
import RollingNumber from '../../components/RollingNumber.jsx';
import { useEffect, useMemo, useState } from 'react';
import { CircleCheck, Clock } from 'lucide-react';
import { AmountInput, Button, ErrorText, Field, Segmented, Spinner } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney, parseCents } from '../../lib/money.js';
import { formatPrice, formatQty, isDecimal, sanitizeDecimal, seedQuote, usePrice } from '../../lib/market.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { orderPriceText, orderSize } from './format.js';

const SIDE_LABEL = { buy: 'Buy', sell: 'Sell', short: 'Short', cover: 'Cover' };

export default function OrderPanel({ familyId, symbol, portfolio, onPlaced }) {
  const { version } = useFamily();
  const askPin = usePin();
  const [inst, setInst] = useState(null);
  const [loadError, setLoadError] = useState(null);
  const [side, setSide] = useState('buy');
  const [mode, setMode] = useState('dollars');
  const [type, setType] = useState('market');
  const [amount, setAmount] = useState('');
  const [qty, setQty] = useState('');
  const [price, setPrice] = useState('');
  const [reviewing, setReviewing] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  const [placed, setPlaced] = useState(null);
  const live = usePrice(familyId, symbol);

  useEffect(() => {
    let alive = true;
    rpc('instrument', { family_id: familyId, symbol })
      .then((r) => { if (alive) { seedQuote(r); setInst(r); setLoadError(null); } })
      .catch((err) => { if (alive) setLoadError(err); });
    return () => { alive = false; };
  }, [familyId, symbol, version]);

  // The placed order as it is now: fills and cancels arrive as realtime events.
  const [latest, setLatest] = useState(null);
  const placedId = placed?.id;
  useEffect(() => {
    if (!placedId) return undefined;
    let alive = true;
    rpc('orders', { family_id: familyId, kid_id: null, status: null, before_seq: null, limit: 20 })
      .then((r) => { const o = r.orders.find((x) => x.id === placedId); if (alive && o) setLatest(o); })
      .catch(() => {});
    return () => { alive = false; };
  }, [familyId, placedId, version]);

  // A new symbol starts a fresh ticket.
  const [lastSymbol, setLastSymbol] = useState(symbol);
  if (symbol !== lastSymbol) {
    setLastSymbol(symbol);
    setInst(null);
    setSide('buy');
    setAmount('');
    setQty('');
    setPrice('');
    setReviewing(false);
    setError(null);
    setPlaced(null);
  }

  const pos = inst?.position;
  const isStock = inst && inst.kind !== 'crypto';
  const sides = ['buy', 'sell', 'short', 'cover'].filter((s) => {
    if (!inst) return s === 'buy';
    if (s === 'buy') return pos?.side !== 'short';
    if (s === 'sell') return pos?.side === 'long';
    if (s === 'short') return isStock && inst.shortable && portfolio.controls.shorting_enabled && pos?.side !== 'long';
    return pos?.side === 'short';
  });
  const effSide = sides.includes(side) ? side : sides[0];
  const dollarsOk = (effSide === 'buy' || effSide === 'sell') && inst?.fractionable !== false;
  const effMode = dollarsOk ? mode : 'shares';
  const wholeOnly = effSide === 'short' || effSide === 'cover' || inst?.fractionable === false;

  const lastPrice = live?.price ?? inst?.price;
  const refPrice = type === 'limit' || type === 'stop' ? (isDecimal(price) ? price : null) : lastPrice;
  const cents = effMode === 'dollars' ? parseCents(amount) : null;
  const qtyOk = effMode === 'shares' && isDecimal(qty, wholeOnly ? 0 : 8);
  const estimate = effMode === 'dollars' ? cents
    : qtyOk && refPrice ? Math.round(Number(qty) * Number(refPrice) * 100) : null;
  const ownedQty = pos ? pos.quantity.replace('-', '') : null;

  const form = useMemo(() => ({
    family_id: familyId,
    symbol,
    side: effSide,
    type,
    amount_cents: effMode === 'dollars' ? cents : null,
    quantity: effMode === 'shares' ? qty : null,
    limit_price: type === 'limit' ? price : null,
    stop_price: type === 'stop' ? price : null,
  }), [familyId, symbol, effSide, type, effMode, cents, qty, price]);
  const formKey = JSON.stringify(form);
  // One key per reviewed order; a changed order gets a new one.
  const idempotencyKey = useMemo(() => newIdempotencyKey(), [formKey]); // eslint-disable-line react-hooks/exhaustive-deps

  const valid = inst?.tradable !== false
    && (effMode === 'dollars' ? cents >= 100 : qtyOk)
    && (type === 'market' || isDecimal(price));

  async function submit() {
    setError(null);
    setBusy(true);
    try {
      const r = await askPin((pin) => rpc('place_order', { ...form, pin, idempotency_key: idempotencyKey }),
        { title: 'Confirm order', subtitle: `${SIDE_LABEL[effSide]} ${symbol}` });
      if (r) {
        setPlaced(r.order);
        setReviewing(false);
        setAmount('');
        setQty('');
        onPlaced?.(r.order);
      }
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  if (!inst) {
    return (
      <div className="grid place-items-center p-6">
        {loadError ? <ErrorText error={loadError} /> : <Spinner />}
      </div>
    );
  }

  const shownOrder = placed && (latest?.id === placed.id ? latest : placed);

  return (
    <div className="flex flex-col gap-4">
      <div>
        <p className="text-[20px] font-bold">{symbol}</p>
        <p className="truncate text-[13px] text-muted">{inst.name}</p>
        <p className="mt-1 text-[24px] font-semibold tabular-nums"><RollingNumber value={Number(lastPrice)} format={formatPrice} pulse /></p>
        {pos && (
          <p className="text-[13px] text-muted">
            {pos.side === 'short' ? 'Short' : 'You own'} {formatQty(ownedQty)} · {formatMoney(pos.value_cents)}
          </p>
        )}
      </div>

      {!reviewing ? (
        <>
          <Segmented label="Side" value={effSide} onChange={(s) => { setSide(s); setPlaced(null); }}
            options={sides.map((s) => [s, SIDE_LABEL[s]])} />
          {dollarsOk && (
            <Segmented label="Size in" value={effMode} onChange={setMode} options={[['dollars', 'Dollars'], ['shares', isStock ? 'Shares' : 'Coins']]} />
          )}
          {effMode === 'dollars' ? (
            <AmountInput value={amount} onChange={setAmount} hint="At least $1." />
          ) : (
            <Field label={isStock ? 'Shares' : 'Coins'} hint={wholeOnly ? 'Whole shares only.' : null}>
              <div className="flex gap-2">
                <input inputMode="decimal" className="field tabular-nums" placeholder="0" value={qty}
                  onChange={(e) => setQty(wholeOnly ? sanitizeDecimal(e.target.value, 0).replace('.', '') : sanitizeDecimal(e.target.value, 8))} />
                {(effSide === 'sell' || effSide === 'cover') && ownedQty && (
                  <Button variant="secondary" className="h-auto px-3 text-[14px]" onClick={() => setQty(ownedQty)}>All</Button>
                )}
              </div>
            </Field>
          )}
          <Segmented label="Order type" value={type} onChange={setType} options={[['market', 'Market'], ['limit', 'Limit'], ['stop', 'Stop']]} />
          {type !== 'market' && (
            <Field label={type === 'limit' ? 'Limit price' : 'Stop price'}
              hint={type === 'limit'
                ? (effSide === 'buy' || effSide === 'cover' ? 'Fills at this price or lower.' : 'Fills at this price or higher.')
                : (effSide === 'buy' || effSide === 'cover' ? 'Becomes a market order at or above this price.' : 'Becomes a market order at or below this price.')}>
              <div className="field flex items-center gap-1 focus-within:ring-2">
                <span className="text-muted">$</span>
                <input inputMode="decimal" value={price} placeholder={lastPrice ?? '0.00'} aria-label="Price"
                  onChange={(e) => setPrice(sanitizeDecimal(e.target.value, 8))}
                  className="w-full bg-transparent tabular-nums outline-none placeholder:text-muted/70" />
              </div>
            </Field>
          )}
          <dl className="grid grid-cols-2 gap-y-1 text-[14px]">
            <dt className="text-muted">{effSide === 'sell' || effSide === 'short' ? 'Estimated proceeds' : 'Estimated cost'}</dt>
            <dd className="text-right tabular-nums">{estimate != null ? formatMoney(estimate) : '—'}</dd>
            {effSide === 'short' && (
              <>
                <dt className="text-muted">Margin held</dt>
                <dd className="text-right tabular-nums">{estimate != null ? formatMoney(Math.ceil(estimate / 2)) : '—'}</dd>
              </>
            )}
            <dt className="text-muted">Buying power</dt>
            <dd className="text-right tabular-nums">{formatMoney(portfolio.buying_power_cents)}</dd>
          </dl>
          <Button disabled={!valid || !portfolio.controls.trading_enabled && (effSide === 'buy' || effSide === 'short')}
            onClick={() => { setError(null); setReviewing(true); }}>
            Review
          </Button>
        </>
      ) : (
        <div className="flex flex-col gap-3 rounded-tile bg-surface-2/60 p-4">
          <p className="section-label">Review</p>
          <p className="text-[17px] font-semibold">
            {SIDE_LABEL[effSide]} {effMode === 'dollars' ? formatMoney(cents) : `${formatQty(qty)} ${isStock ? 'shares' : ''}`} of {symbol}
          </p>
          <p className="text-[14px] text-muted">
            {type === 'market' ? 'At the market price.' : `${type === 'limit' ? 'Limit' : 'Stop'} ${formatPrice(price)}. Open up to 30 days.`}
            {estimate != null && ` About ${formatMoney(estimate)}.`}
            {effSide === 'short' && ' Half the value is held as margin. If the price climbs too far, it is bought back automatically.'}
            {isStock && type === 'market' && ' Stock orders fill when the market is open.'}
          </p>
          <ErrorText error={error} />
          <div className="flex gap-2">
            <Button className="flex-1" busy={busy} onClick={submit}>Place order</Button>
            <Button variant="secondary" onClick={() => setReviewing(false)}>Edit</Button>
          </div>
        </div>
      )}
      {!reviewing && <ErrorText error={error} />}

      {shownOrder && (
        <div className="flex items-start gap-3 rounded-tile bg-surface-2/60 p-3 text-[14px]" role="status">
          {shownOrder.status === 'filled' ? <CircleCheck className="mt-0.5 size-4 text-gain" /> : <Clock className="mt-0.5 size-4 text-accent-text" />}
          <p>
            <span className="font-semibold">
              {shownOrder.status === 'filled' ? 'Filled' : shownOrder.status === 'open' ? (shownOrder.type === 'market' ? 'Filling…' : 'Order placed') : 'Canceled'}
            </span>{' '}
            {SIDE_LABEL[shownOrder.side]} {orderSize(shownOrder)} {shownOrder.symbol} {orderPriceText(shownOrder)}
            {shownOrder.status === 'filled' && shownOrder.fill_cents != null && ` · ${formatMoney(shownOrder.fill_cents)}`}
          </p>
        </div>
      )}
    </div>
  );
}
