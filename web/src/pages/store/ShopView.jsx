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
    <div className="flex flex-col gap-5">
      <header className="flex items-end justify-between gap-4">
        <h1 className="title text-[28px] lg:text-[32px]">Store</h1>
        <p className="text-[15px] text-muted">You have <span className="font-semibold text-ink tabular-nums">{formatMoney(home.balances.cash_cents)}</span></p>
      </header>
      {data.items.length === 0 ? (
        <Card><EmptyState pose="shrug" title="The store is empty" body="Ask a parent to add something to buy." /></Card>
      ) : (
        <ul className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
          {data.items.map((item) => (
            <li key={item.item_id}><ItemTile familyId={familyId} item={item} onClick={() => setBuyingId(item.item_id)} /></li>
          ))}
        </ul>
      )}
      <OrdersList orders={data.my_orders} />
      {buying && <BuyModal item={buying} onClose={() => setBuyingId(null)} onBought={reload} />}
    </div>
  );
}
