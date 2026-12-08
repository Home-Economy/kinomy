import { ShoppingBag } from 'lucide-react';
import { Card } from '../../components/ui.jsx';
import { formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';
import LineArt from './LineArt.jsx';
import { saleArt, statusLabel } from './saleText.js';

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
  const art = saleArt(sale);
  return (
    <span aria-hidden className="grid size-10 shrink-0 place-items-center rounded-full bg-surface-2 text-[20px]">
      {art ? <LineArt icon={art.icon} emoji={art.emoji} size={22} /> : <ShoppingBag className="size-[18px] text-accent-text" />}
    </span>
  );
}

export function SaleRow({ sale, sub, right, onClick }) {
  const main = (
    <>
      <SaleIcon sale={sale} />
      <span className="min-w-0 flex-1">
        <span className="block truncate text-[16px] font-semibold">{sale.memo}</span>
        <span className="block truncate text-[14px] text-muted">
          {sub ?? <><span className={STATUS_COLOR[sale.status] ?? ''}>{statusLabel(sale)}</span> · {relative(sale.paid_at ?? sale.created_at)}</>}
        </span>
      </span>
    </>
  );
  return (
    <li className="flex items-center gap-3">
      {onClick ? (
        <button type="button" onClick={onClick}
          className="-mx-2 flex min-w-0 flex-1 items-center gap-3 rounded-field px-2 py-3 text-left transition hover:bg-surface-2">
          {main}
        </button>
      ) : <div className="flex min-w-0 flex-1 items-center gap-3 py-3">{main}</div>}
      {right ?? (
        <span className={`text-[16px] font-semibold tabular-nums ${sale.status === 'refunded' ? 'text-muted line-through' : ''}`}>
          {formatMoney(sale.total_cents)}
        </span>
      )}
    </li>
  );
}
