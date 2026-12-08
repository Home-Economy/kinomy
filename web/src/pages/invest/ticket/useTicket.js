// Order ticket state for one symbol: which sides are allowed, the size
// (dollars, shares, or a % that the server sizes), prices, exits, estimates,
// and the place_order body. Prices (entry, auto-sell, loss limit) live in
// the shared trade plan so the chart can drag them.
import { useEffect, useMemo, useState } from 'react';
import { newIdempotencyKey, rpc } from '../../../lib/api.js';
import { parseCents } from '../../../lib/money.js';
import { decimalText, isDecimal, seedQuote, usePrice } from '../../../lib/market.js';
import { useFamily } from '../../../state/FamilyProvider.jsx';
import { setPlan, usePlan } from '../tradePlan.js';

export const SIDE_LABEL = { buy: 'Buy', sell: 'Sell', short: 'Short', cover: 'Cover' };
export const PCTS = [25, 50, 75, 100];
const ENTRY_SIDES = ['buy', 'short'];

/** A price as an API decimal string, to the cent (or 6 places under $1), never scientific notation. */
export const priceText = (n) => (Number.isFinite(n) && n > 0 ? decimalText(n, n < 1 ? 6 : 2) : '');

export function useTicket({ familyId, symbol, portfolio, refreshKey = 0 }) {
  const { versions } = useFamily();
  const [inst, setInst] = useState(null);
  const [loadError, setLoadError] = useState(null);
  const [side, setSide] = useState('buy');
  const [type, setType] = useState('market');
  const [unit, setUnit] = useState('dollars');
  const [amount, setAmount] = useState('');
  const [qty, setQty] = useState('');
  const [sizePct, setSizePct] = useState(null);
  const [tpOn, setTpOn] = useState(false);
  const [slOn, setSlOn] = useState(false);
  const live = usePrice(familyId, symbol);
  const plan = usePlan(symbol);

  useEffect(() => {
    let alive = true;
    rpc('instrument', { family_id: familyId, symbol })
      .then((r) => { if (alive) { seedQuote(r); setInst(r); setLoadError(null); } })
      .catch((err) => { if (alive) setLoadError(err); });
    return () => { alive = false; };
  }, [familyId, symbol, versions.invest, refreshKey]);

  // A new symbol starts a fresh ticket (the effect below drops the old draft).
  const [lastSymbol, setLastSymbol] = useState(symbol);
  if (symbol !== lastSymbol) {
    setLastSymbol(symbol);
    setInst(null);
    setSide('buy');
    setAmount('');
    setQty('');
    setSizePct(null);
    setTpOn(false);
    setSlOn(false);
  }
  useEffect(() => () => setPlan(symbol, null), [symbol]);

  const pos = inst?.position ?? null;
  const isStock = Boolean(inst && inst.kind !== 'crypto');
  const sides = ['buy', 'sell', 'short', 'cover'].filter((s) => {
    if (!inst) return s === 'buy';
    if (s === 'buy') return pos?.side !== 'short';
    if (s === 'sell') return pos?.side === 'long';
    if (s === 'short') return inst.shortable && portfolio.controls.shorting_enabled && pos?.side !== 'long';
    return pos?.side === 'short';
  });
  const effSide = sides.includes(side) ? side : sides[0];
  const isEntry = ENTRY_SIDES.includes(effSide);
  const long = effSide === 'buy' || effSide === 'sell';
  const dollarsOk = (effSide === 'buy' || effSide === 'sell') && inst?.fractionable !== false;
  const effUnit = dollarsOk ? unit : 'shares';
  // Stock shorts are whole shares; coins short and cover in fractions like buys.
  const wholeOnly = (isStock && (effSide === 'short' || effSide === 'cover')) || inst?.fractionable === false;

  const entry = type === 'market' ? null : (plan?.entry ?? '');
  const lastPrice = live?.price ?? inst?.price ?? null;
  const refPrice = type === 'market' ? Number(lastPrice) : (isDecimal(entry) ? Number(entry) : NaN);

  // Size: a % uses the server's Max as a preview; the server sizes it for real.
  const max = inst?.max?.[effSide] ?? null;
  const cents = effUnit === 'dollars' ? parseCents(amount) : null;
  const qtyOk = effUnit === 'shares' && isDecimal(qty, wholeOnly ? 0 : 8);
  let estQty = null;
  let estCents = null;
  if (sizePct) {
    if (max?.amount_cents != null) estCents = Math.floor((max.amount_cents * sizePct) / 100);
    else if (max?.quantity != null) {
      const q = Number(max.quantity) * sizePct / 100;
      estQty = wholeOnly ? Math.floor(q) : Math.floor(q * 1e8) / 1e8;
    }
  } else if (effUnit === 'dollars') estCents = cents;
  else if (qtyOk) estQty = Number(qty);
  if (estQty == null && estCents != null && refPrice > 0) estQty = estCents / 100 / refPrice;
  if (estCents == null && estQty != null && refPrice > 0) estCents = Math.round(estQty * refPrice * 100);

  // Exits: prices in the plan, checked against the entry before sending.
  const tp = isEntry && tpOn ? (plan?.tp ?? '') : null;
  const sl = isEntry && slOn ? (plan?.sl ?? '') : null;
  const entryLong = effSide === 'buy';
  const exitError = (() => {
    if (!(refPrice > 0)) return null;
    if (tp != null && isDecimal(tp) && (entryLong ? Number(tp) <= refPrice : Number(tp) >= refPrice)) {
      return entryLong ? 'Auto-sell has to be above the price.' : 'Auto-sell has to be below the price for a short.';
    }
    if (sl != null && isDecimal(sl) && (entryLong ? Number(sl) >= refPrice : Number(sl) <= refPrice)) {
      return entryLong ? 'Loss limit has to be below the price.' : 'Loss limit has to be above the price for a short.';
    }
    return null;
  })();

  // Keep the chart's draft in step with the ticket.
  const estQtyText = estQty ? decimalText(estQty, 8) : null;
  useEffect(() => {
    if (!isEntry) {
      setPlan(symbol, {
        side: effSide, tp: null, sl: null, qty: null,
        ...(type === 'market' ? { entry: null } : {}),
      });
      return;
    }
    setPlan(symbol, {
      side: effSide, qty: estQtyText,
      ...(type === 'market' ? { entry: null } : {}), ...(tpOn ? {} : { tp: null }), ...(slOn ? {} : { sl: null }),
    });
  }, [symbol, effSide, isEntry, estQtyText, tpOn, slOn, type]);

  const cryptoShortMinOk = isStock || effSide !== 'short' || !(refPrice > 0) || estCents == null || estCents >= 100;
  const sizeOk = sizePct ? max != null : effUnit === 'dollars' ? cents >= 100 : (qtyOk && cryptoShortMinOk);
  const sizeHint = (() => {
    if (sizePct) return null;
    if (effUnit === 'dollars' && cents != null && cents > 0 && cents < 100) return 'Minimum order is $1.00.';
    if (!isStock && effSide === 'short' && qtyOk && estCents != null && estCents < 100) return 'Crypto shorts have a $1.00 minimum.';
    if (max != null) {
      if (effUnit === 'dollars' && max.amount_cents != null && cents != null && cents > max.amount_cents) {
        return 'Exceeds your available investing limit.';
      }
      if (effUnit === 'shares' && max.quantity != null && qtyOk && Number(qty) > Number(max.quantity)) {
        return effSide === 'sell' || effSide === 'cover' ? 'Exceeds your open position.' : 'Exceeds your available limit.';
      }
    }
    return null;
  })();
  const exitsOk = (tp == null || isDecimal(tp)) && (sl == null || isDecimal(sl)) && !exitError;
  const tradingOff = !portfolio.controls.trading_enabled && isEntry;
  const valid = inst?.tradable !== false && sizeOk && (type === 'market' || isDecimal(entry)) && exitsOk && !tradingOff;

  const body = useMemo(() => ({
    family_id: familyId,
    symbol,
    side: effSide,
    type,
    amount_cents: !sizePct && effUnit === 'dollars' ? cents : null,
    quantity: !sizePct && effUnit === 'shares' ? qty : null,
    size_pct: sizePct,
    limit_price: type === 'limit' ? entry : null,
    stop_price: type === 'stop' ? entry : null,
    take_profit_price: tp || null,
    stop_loss_price: sl || null,
  }), [familyId, symbol, effSide, type, sizePct, effUnit, cents, qty, entry, tp, sl]);
  const bodyKey = JSON.stringify(body);
  // One key per distinct order, so a retry of the same click can't place it twice.
  const idempotencyKey = useMemo(() => newIdempotencyKey(), [bodyKey]); // eslint-disable-line react-hooks/exhaustive-deps

  const replacesExits = isEntry && (tpOn || slOn) && (pos?.exits?.take_profit || pos?.exits?.stop_loss) ? pos.exits : null;

  function changeSide(nextSide) {
    setSide(nextSide);
    setSizePct(null);
    if ((nextSide === 'buy' || nextSide === 'short') && nextSide !== effSide && (tpOn || slOn) && refPrice > 0) {
      const dir = nextSide === 'buy' ? 1 : -1;
      setPlan(symbol, {
        ...(tpOn ? { tp: priceText(refPrice * (1 + 0.1 * dir)) } : {}),
        ...(slOn ? { sl: priceText(refPrice * (1 - 0.05 * dir)) } : {}),
      });
    }
  }

  function changeType(nextType) {
    setType(nextType);
    if (nextType !== 'market' && !plan?.entry && Number(lastPrice) > 0) {
      setPlan(symbol, { entry: priceText(Number(lastPrice)) });
    }
  }

  function changeUnit(nextUnit) {
    if (nextUnit === effUnit) return;
    if (!sizePct && refPrice > 0) {
      if (nextUnit === 'shares' && cents > 0) {
        const q = cents / 100 / refPrice;
        setQty(wholeOnly ? String(Math.floor(q) || '') : decimalText(q, 8));
      } else if (nextUnit === 'dollars' && qtyOk) {
        setAmount((Number(qty) * refPrice).toFixed(2));
      }
    }
    setUnit(nextUnit);
  }

  function reset() {
    setAmount('');
    setQty('');
    setSizePct(null);
    setTpOn(false);
    setSlOn(false);
    setPlan(symbol, { entry: null, tp: null, sl: null });
  }

  return {
    inst, loadError, pos, isStock, sides, side: effSide, setSide: changeSide, type, setType: changeType,
    unit: effUnit, setUnit: changeUnit, dollarsOk, wholeOnly, amount, setAmount, qty, setQty, sizePct, setSizePct,
    max, entry, lastPrice, refPrice, long, isEntry, tpOn, setTpOn, slOn, setSlOn, tp, sl, exitError, sizeHint,
    estQty, estCents, valid, tradingOff, body, idempotencyKey, replacesExits, reset,
    setEntry: (v) => setPlan(symbol, { entry: v }),
    setTp: (v) => setPlan(symbol, { tp: v }),
    setSl: (v) => setPlan(symbol, { sl: v }),
  };
}
