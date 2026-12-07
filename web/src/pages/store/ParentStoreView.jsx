import { useState } from 'react';
import { Link } from 'react-router';
import { ArrowDown, ArrowUp, Plus, Store } from 'lucide-react';
import { Button, Card, EmptyState, ErrorText, IconButton, pillClass, Segmented, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import CardsSection from './CardsSection.jsx';
import ItemArt from './ItemArt.jsx';
import ItemEditorModal from './ItemEditorModal.jsx';
import { SaleRow } from './OrdersList.jsx';
import SaleModal from './SaleModal.jsx';
import SalesList from './SalesList.jsx';

/** The parent's store: what to hand over, the items, sales and cards. */
export default function ParentStoreView({ store }) {
  const { data, error, reload } = store;
  const [tab, setTab] = useState('handover');
  if (!data) return error ? <ErrorText error={error} /> : <div className="grid place-items-center py-24"><Spinner /></div>;
  const pending = data.to_hand_over.length;

  return (
    <div className="flex flex-col gap-5">
      <header className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="display text-[32px] lg:text-[36px]">Store</h1>
          <p className="mt-1 text-[14px] text-muted">Manage items, fulfill kid orders, or run the register.</p>
        </div>
        <Link to="/register" className={pillClass('primary')}><Store className="size-4" /> Open register</Link>
      </header>
      <Segmented label="Section" value={tab} onChange={setTab} options={[
        ['handover', pending ? `To hand over (${pending})` : 'To hand over'],
        ['items', 'Items'], ['sales', 'Sales'], ['cards', 'Cards'],
      ]} />
      {tab === 'handover' && <HandOver sales={data.to_hand_over} onChanged={reload} />}
      {tab === 'items' && <Items items={data.items} onChanged={reload} />}
      {tab === 'sales' && <SalesList />}
      {tab === 'cards' && <CardsSection cards={data.cards} onChanged={reload} />}
    </div>
  );
}

function HandOver({ sales, onChanged }) {
  const { familyId, refresh } = useFamily();
  const [open, setOpen] = useState(null);
  const [error, setError] = useState(null);
  const handOver = (s) => async () => {
    setError(null);
    try {
      await rpc('mark_handed_over', { family_id: familyId, sale_id: s.sale_id });
      onChanged();
      refresh();
    } catch (err) { setError(err); }
  };
  return (
    <Card className="overflow-hidden p-0">
      <div className="flex items-center justify-between border-b border-divider px-5 py-3.5">
        <h2 className="section-label">To hand over</h2>
        {sales.length > 0 && <span className="text-[12px] font-semibold tabular-nums text-muted">{sales.length}</span>}
      </div>
      <div className="px-5 py-1">
        <ErrorText error={error} />
        {sales.length === 0 ? (
          <EmptyState title="All handed over" body="When a kid buys something on their phone, it waits here until you give it to them." />
        ) : (
          <ul className="divide-y divide-divider">
            {sales.map((s) => (
              <SaleRow key={s.sale_id} sale={s} onClick={() => setOpen(s)}
                sub={`${s.kid.display_name} · ${formatMoney(s.total_cents)} · ${relative(s.paid_at)}`}
                right={<Button className="min-h-[36px] px-3.5 py-1.5 text-[14px]" onClick={handOver(s)}>Handed over</Button>} />
            ))}
          </ul>
        )}
      </div>
      {open && <SaleModal sale={open} onClose={() => setOpen(null)} onChanged={onChanged} />}
    </Card>
  );
}

function Items({ items, onChanged }) {
  const { familyId } = useFamily();
  const [editing, setEditing] = useState(null); // item | 'new'
  const [error, setError] = useState(null);

  async function move(index, delta) {
    const ids = items.map((i) => i.item_id);
    [ids[index], ids[index + delta]] = [ids[index + delta], ids[index]];
    setError(null);
    try {
      await rpc('reorder_store_items', { family_id: familyId, item_ids: ids });
      onChanged();
    } catch (err) { setError(err); }
  }

  return (
    <Card className="overflow-hidden p-0">
      <div className="flex items-center justify-between border-b border-divider px-5 py-3">
        <h2 className="section-label">Items</h2>
        <Button variant="ghost" className="min-h-[34px] px-3 py-1 text-[14px]" onClick={() => setEditing('new')}><Plus className="size-4" /> Add</Button>
      </div>
      <div className="px-5 py-1">
        <ErrorText error={error} />
        {items.length === 0 ? (
          <EmptyState pose="thinking" title="Nothing for sale yet" body="Add treats, screen time or privileges, and price them in kinomy dollars.">
            <Button onClick={() => setEditing('new')}><Plus className="size-4" /> Add an item</Button>
          </EmptyState>
        ) : (
          <ul className="divide-y divide-divider">
            {items.map((item, i) => (
              <li key={item.item_id} className="flex items-center gap-3 py-2.5">
                <button type="button" onClick={() => setEditing(item)} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                  <ItemArt familyId={familyId} item={item} className="size-11 shrink-0 rounded-field border border-line" emojiClass="text-[22px]" />
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[15px] font-semibold">{item.name}</span>
                    <span className="block truncate text-[13px] text-muted">
                      <span className="tabular-nums">{formatMoney(item.price_cents)}</span>
                      {' · '}{item.stock == null ? 'Unlimited' : item.stock === 0 ? 'Sold out' : `${item.stock} left`}
                      {!item.kid_can_buy && ' · Register only'}
                    </span>
                  </span>
                </button>
                <div className="flex gap-1">
                  <IconButton label={`Move ${item.name} up`} className="size-8 disabled:opacity-30" disabled={i === 0} onClick={() => move(i, -1)}><ArrowUp className="size-3.5" /></IconButton>
                  <IconButton label={`Move ${item.name} down`} className="size-8 disabled:opacity-30" disabled={i === items.length - 1} onClick={() => move(i, 1)}><ArrowDown className="size-3.5" /></IconButton>
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>
      {editing && (
        <ItemEditorModal item={editing === 'new' ? null : editing} onClose={() => setEditing(null)}
          onSaved={() => { setEditing(null); onChanged(); }} />
      )}
    </Card>
  );
}
