import { ShoppingBag } from 'lucide-react';
import { Card } from '../../components/ui.jsx';
import { formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';
import { saleEmoji, statusLabel } from './saleText.js';

const STATUS_COLOR = { to_hand_over: 'text-caramel', handed_over: 'text-gain', refunded: 'text-muted' };

/** The kid's recent store orders and where each one is. */
export default function OrdersList({ orders }) {
  if (!orders.length) return null;
  return (
    <Card>
      <h2 className="section-label mb-1">Your orders</h2>
      <ul className="divide-y divide-divider">
        {orders.map((o) => <SaleRow key={o.sale_id} sale={o} />)}
      </ul>
    </Card>
  );
}

export function SaleIcon({ sale }) {
  const emoji = saleEmoji(sale);
  return (
    <span aria-hidden className="grid size-10 shrink-0 place-items-center rounded-full bg-surface-2 text-[20px]">
      {emoji ?? <ShoppingBag className="size-[18px] text-accent-text" />}
    </span>
  );
}

export function SaleRow({ sale, sub, right, onClick }) {
  const main = (
    <>
      <SaleIcon sale={sale} />
      <span className="min-w-0 flex-1">
        <span className="block truncate text-[15px] font-semibold">{sale.memo}</span>
        <span className="block truncate text-[13px] text-muted">
          {sub ?? <><span className={STATUS_COLOR[sale.status] ?? ''}>{statusLabel(sale)}</span> · {relative(sale.paid_at ?? sale.created_at)}</>}
        </span>
      </span>
    </>
  );
  return (
    <li className="flex flex-wrap items-center gap-x-3 pb-1 sm:flex-nowrap sm:pb-0">
      {onClick ? (
        <button type="button" onClick={onClick}
          className="-mx-2 flex min-w-[12rem] flex-1 items-center gap-3 rounded-md px-2 py-3 text-left transition hover:bg-surface-2">
          {main}
        </button>
      ) : <div className="flex min-w-0 flex-1 items-center gap-3 py-3">{main}</div>}
      {right ? <div className="ml-auto pb-2 sm:pb-0">{right}</div> : (
        <span className={`money ml-auto text-[15px] font-semibold ${sale.status === 'refunded' ? 'text-muted line-through' : ''}`}>
          {formatMoney(sale.total_cents)}
        </span>
      )}
    </li>
  );
}
