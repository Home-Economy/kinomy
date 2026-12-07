// What the chart's trade overlay shows for one symbol, and what its drags do:
// the ticket's draft (trade plan), the position with its exits, and the open
// limit/stop orders. Drops go to the server through the 15-minute unlock;
// on an error or a cancelled PIN the desk reloads, so the lines snap back.
import { useMemo } from 'react';
import { rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { formatQty } from '../../lib/market.js';
import { useTradeAuth } from './TradeAuth.jsx';
import { setPlan, usePlan } from './tradePlan.js';

const num = (s) => (s == null || s === '' ? null : Number(s));

export function useChartTrade({ familyId, symbol, portfolio, openOrders, reload, onError, interactive = true }) {
  const { withAuth } = useTradeAuth();
  const plan = usePlan(symbol);

  const position = portfolio?.positions.find((p) => p.symbol === symbol) ?? null;
  const live = useMemo(() => (position ? {
    long: position.side === 'long',
    qty: Math.abs(Number(position.quantity)),
    avg: Number(position.avg_cost),
    tp: num(position.exits?.take_profit?.price),
    sl: num(position.exits?.stop_loss?.price),
    openedAt: Math.floor(Date.parse(position.opened_at) / 1000),
  } : null), [position]);

  const orders = useMemo(() => openOrders
    .filter((o) => o.symbol === symbol && !o.exit_role && o.type !== 'market')
    .map((o) => ({
      id: o.id, side: o.side, type: o.type, raw: o,
      price: Number(o.limit_price ?? o.stop_price),
      qty: num(o.quantity), qtyText: o.quantity != null ? formatQty(o.quantity) : formatMoney(o.amount_cents),
      tp: num(o.take_profit_price), sl: num(o.stop_loss_price),
    })), [openOrders, symbol]);

  const handlers = useMemo(() => {
    const send = async (fn) => {
      try {
        await fn();
      } catch (err) {
        onError?.(err);
      } finally {
        reload?.();
      }
    };
    const setExits = (tp, sl) => send(() => withAuth((auth) => rpc('set_position_exits', {
      family_id: familyId, symbol, take_profit_price: tp, stop_loss_price: sl, ...auth,
    })));
    const base = { onPlanDrag: (patch) => setPlan(symbol, patch), onError: (err) => onError?.(err) };
    if (!interactive) return base;
    return {
      ...base,
      onExitsDrop: ({ tp, sl }) => setExits(tp, sl),
      onExitRemove: (role) => setExits(
        role === 'take_profit' ? null : position?.exits?.take_profit?.price ?? null,
        role === 'stop_loss' ? null : position?.exits?.stop_loss?.price ?? null,
      ),
      onOrderDrop: (o, { price, tp, sl }) => send(() => withAuth((auth) => rpc('modify_order', {
        family_id: familyId, order_id: o.id,
        limit_price: o.type === 'limit' ? price : null, stop_price: o.type === 'stop' ? price : null,
        take_profit_price: tp, stop_loss_price: sl, ...auth,
      }))),
      onOrderCancel: (o) => send(() => rpc('cancel_order', { family_id: familyId, order_id: o.id })),
    };
  }, [familyId, symbol, position, withAuth, reload, onError, interactive]);

  return useMemo(() => ({ plan, live, orders, handlers }), [plan, live, orders, handlers]);
}
