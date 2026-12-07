// What happened to the order just placed: filling, working (limit/stop),
// filled with its price and total, or canceled. Updates from realtime events.
import { CircleCheck, CircleX, Clock, X } from 'lucide-react';
import { formatMoney } from '../../../lib/money.js';
import { formatPrice, formatQty } from '../../../lib/market.js';

const DONE = { buy: 'Bought', sell: 'Sold', short: 'Shorted', cover: 'Covered' };
const DOING = { buy: 'Buy', sell: 'Sell', short: 'Short', cover: 'Cover' };

function sizeText(o) {
  if (o.status === 'filled' && o.fill_quantity) return formatQty(o.fill_quantity);
  if (o.amount_cents != null) return formatMoney(o.amount_cents);
  return formatQty(o.quantity);
}

export default function FilledCard({ order: o, exits, onCancel, onDismiss }) {
  if (!o) return null;
  const filled = o.status === 'filled';
  const open = o.status === 'open';
  const Icon = filled ? CircleCheck : open ? Clock : CircleX;
  const tone = filled ? 'text-gain' : open ? 'text-accent-text' : 'text-muted';
  const title = filled ? 'Filled' : open ? (o.type === 'market' ? 'Filling' : 'Working') : o.status === 'expired' ? 'Expired' : 'Canceled';
  const line = filled
    ? `${DONE[o.side]} ${sizeText(o)} ${o.symbol} at ${formatPrice(o.fill_price)}`
    : `${DOING[o.side]} ${sizeText(o)} ${o.symbol}${o.type === 'limit' ? ` at ${formatPrice(o.limit_price)} or better` : o.type === 'stop' ? ` once it reaches ${formatPrice(o.stop_price)}` : ''}`;
  const watching = filled && exits && (exits.take_profit || exits.stop_loss);
  const pending = open && (o.take_profit_price || o.stop_loss_price);

  return (
    <div role="status" className={`animate-rise rounded-xl p-3.5 ring-1 ${filled ? 'bg-gain/8 ring-gain/30' : 'bg-bg/70 ring-divider'}`}>
      <div className="flex items-start gap-2.5">
        <Icon className={`mt-0.5 size-5 shrink-0 ${tone} ${open && o.type === 'market' ? 'animate-pulse' : ''}`} />
        <div className="min-w-0 flex-1">
          <p className={`text-[15px] font-bold ${tone}`}>{title}</p>
          <p className="text-[14px] tabular-nums">{line}</p>
          {filled && o.fill_cents != null && <p className="text-[13px] tabular-nums text-muted">{formatMoney(o.fill_cents)} total</p>}
          {watching && (
            <p className="mt-1.5 flex flex-wrap gap-x-3 text-[13px] tabular-nums">
              {exits.take_profit && <span className="text-gain">Auto-sell {formatPrice(exits.take_profit.price)}</span>}
              {exits.stop_loss && <span className="text-loss">Loss limit {formatPrice(exits.stop_loss.price)}</span>}
              <span className="text-muted">watching</span>
            </p>
          )}
          {pending && (
            <p className="mt-1.5 text-[13px] text-muted">
              Exits start when it fills
              {o.take_profit_price && <span className="ml-2 text-gain">{formatPrice(o.take_profit_price)}</span>}
              {o.stop_loss_price && <span className="ml-2 text-loss">{formatPrice(o.stop_loss_price)}</span>}
            </p>
          )}
        </div>
        {open && o.type !== 'market' && onCancel ? (
          <button type="button" onClick={() => onCancel(o)}
            className="rounded-lg px-2 py-1 text-[13px] font-semibold text-muted hover:bg-surface-2 hover:text-ink">
            Cancel
          </button>
        ) : !open && (
          <button type="button" aria-label="Dismiss" onClick={onDismiss}
            className="grid size-7 place-items-center rounded-full text-muted hover:bg-surface-2 hover:text-ink">
            <X className="size-4" />
          </button>
        )}
      </div>
    </div>
  );
}
