// Orders: open ones can be canceled (the kid's own, or any kid's by a parent).
import { X } from 'lucide-react';
import { formatMoney } from '../../lib/money.js';
import { orderPriceText, orderSize } from './format.js';

const SIDE = { buy: 'Buy', sell: 'Sell', short: 'Short', cover: 'Cover' };
const STATUS = { open: 'Open', filled: 'Filled', canceled: 'Canceled', expired: 'Expired' };
const REASON = {
  insufficient_funds: 'not enough cash', insufficient_position: 'not enough shares', trading_disabled: 'trading off',
  margin_call: 'margin call', canceled_by_parent: 'by a parent', member_removed: 'removed', expired: 'after 30 days',
  oco: 'other exit filled', replaced: 'new exits set', position_closed: 'position closed',
};

const when = (iso) => new Date(iso).toLocaleString('en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

export default function OrdersTable({ orders, onCancel, onSelect, names, cancelingId }) {
  if (!orders.length) return <p className="py-6 text-center text-[15px] text-muted">No orders.</p>;
  return (
    <ul className="divide-y divide-divider">
      {orders.map((o) => (
        <li key={o.id} className="flex items-center gap-3 py-2.5 text-[14px]">
          <span className={`w-14 shrink-0 font-semibold ${o.side === 'buy' || o.side === 'cover' ? 'text-gain' : 'text-loss'}`}>{SIDE[o.side]}</span>
          <span className="min-w-0 flex-1">
            {onSelect ? (
              <button type="button" onClick={() => onSelect(o.symbol)} className="font-semibold hover:text-accent-text">
                {o.symbol}
              </button>
            ) : (
              <span className="font-semibold">{o.symbol}</span>
            )}
            {o.exit_role === 'take_profit' && (
              <span className="ml-1.5 rounded-full bg-gain/15 px-2 py-0.5 text-[11px] font-semibold text-gain">Auto-sell</span>
            )}
            {o.exit_role === 'stop_loss' && (
              <span className="ml-1.5 rounded-full bg-loss/15 px-2 py-0.5 text-[11px] font-semibold text-loss">Loss limit</span>
            )}
            <span className="ml-2 tabular-nums text-muted">{orderSize(o)} · {orderPriceText(o)}</span>
            <span className="block text-[12px] text-muted">
              {names?.[o.membership_id] ? `${names[o.membership_id]} · ` : ''}
              {when(o.filled_at ?? o.placed_at)}
              {o.status === 'filled' && o.fill_cents != null ? ` · ${formatMoney(o.fill_cents)}` : ''}
            </span>
          </span>
          <span className={`text-[13px] font-semibold ${o.status === 'filled' ? 'text-gain' : o.status === 'open' ? 'text-accent-text' : 'text-muted'}`}>
            {o.status === 'open' && o.type === 'market' ? 'Filling…' : STATUS[o.status]}
            {o.cancel_reason && o.status !== 'filled' && REASON[o.cancel_reason] && (
              <span className="block text-[11px] font-normal">{REASON[o.cancel_reason]}</span>
            )}
          </span>
          {o.status === 'open' && onCancel && (
            <button type="button" aria-label={`Cancel ${o.symbol} order`} disabled={cancelingId === o.id}
              onClick={() => onCancel(o)} className="grid size-8 place-items-center rounded-full text-muted hover:bg-surface-2 hover:text-ink disabled:opacity-40">
              <X className="size-4" />
            </button>
          )}
        </li>
      ))}
    </ul>
  );
}
