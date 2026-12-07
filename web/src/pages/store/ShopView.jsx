import { useState } from 'react';
import { Card, EmptyState, ErrorText, Spinner } from '../../components/ui.jsx';
import { formatMoney } from '../../lib/money.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import BuyModal from './BuyModal.jsx';
import ItemTile from './ItemTile.jsx';
import OrdersList from './OrdersList.jsx';

/** The kid's shop: what they can buy from their phone, and their orders. */
export default function ShopView({ store }) {
  const { familyId, home } = useFamily();
  const { data, error, reload } = store;
  const [buyingId, setBuyingId] = useState(null);
  const buying = data?.items.find((i) => i.item_id === buyingId);

  if (!data) return error ? <ErrorText error={error} /> : <div className="grid place-items-center py-24"><Spinner /></div>;

  return (
    <div className="flex flex-col gap-6">
      <header className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="display text-[32px] lg:text-[36px]">Store</h1>
          <p className="mt-1 text-[14px] text-muted">Buy items with your cash; a parent hands them over.</p>
        </div>
        <div className="rounded-field border border-line bg-surface px-3.5 py-2 text-[14px]">
          <span className="text-muted">Cash </span>
          <span className="font-semibold tabular-nums text-ink">{formatMoney(home.balances.cash_cents)}</span>
        </div>
      </header>
      {data.items.length === 0 ? (
        <Card><EmptyState pose="shrug" title="The store is empty" body="Ask a parent to add something to buy." /></Card>
      ) : (
        <ul className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
          {data.items.map((item) => (
            <li key={item.item_id} className="min-w-0"><ItemTile familyId={familyId} item={item} onClick={() => setBuyingId(item.item_id)} /></li>
          ))}
        </ul>
      )}
      <OrdersList orders={data.my_orders} />
      {buying && <BuyModal item={buying} onClose={() => setBuyingId(null)} onBought={reload} />}
    </div>
  );
}
