import { useState } from 'react';
import { EmptyState, ErrorText, Money, PageHeader, Skeleton } from '../../components/ui.jsx';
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

  if (!data) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader title="Family store" />
        {error ? <ErrorText error={error} /> : (
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
            {[0, 1, 2, 3].map((i) => <Skeleton key={i} className="aspect-[4/5] rounded-lg" />)}
          </div>
        )}
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-6">
      <PageHeader title="Family store" subtitle="Buy here and a parent hands it over. At the register, pay with a code from Home."
        action={<p className="text-[14px] text-muted">You have <Money cents={home.balances.cash_cents} className="text-[17px] font-semibold text-ink" /></p>} />
      {data.items.length === 0 ? (
        <div className="rounded-lg border border-line bg-surface"><EmptyState pose="shrug" title="The store is empty" body="Nothing for sale yet. Ask a parent to stock it." /></div>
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
