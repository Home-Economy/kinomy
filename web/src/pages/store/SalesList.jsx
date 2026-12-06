import { useEffect, useState } from 'react';
import { Button, Card, EmptyState, ErrorText, Segmented, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { SaleRow } from './OrdersList.jsx';
import SaleModal from './SaleModal.jsx';
import { methodLabel, statusLabel } from './saleText.js';

const PAGE = 30;

/** Every paid sale, newest first, with today's total; filter by kid. */
export default function SalesList() {
  const { familyId, home, version } = useFamily();
  const kids = home.members.filter((m) => m.role === 'kid');
  const [kid, setKid] = useState('all');
  const [page, setPage] = useState(null); // { items, today_cents, hasMore }
  const [error, setError] = useState(null);
  const [open, setOpen] = useState(null);
  const kidId = kid === 'all' ? null : kid;

  useEffect(() => {
    let live = true;
    rpc('sales', { family_id: familyId, kid_id: kidId, limit: PAGE }).then(
      (r) => live && setPage({ ...r, hasMore: r.items.length === PAGE }),
      (e) => live && setError(e));
    return () => { live = false; };
  }, [familyId, kidId, version]);

  async function more() {
    const last = page.items.at(-1);
    const r = await rpc('sales', { family_id: familyId, kid_id: kidId, before_seq: last.seq, limit: PAGE });
    setPage((p) => ({ ...p, items: [...p.items, ...r.items], hasMore: r.items.length === PAGE }));
  }

  return (
    <Card className="flex flex-col gap-4">
      <div className="flex items-baseline justify-between">
        <h2 className="section-label">Sales</h2>
        {page && <p className="text-[15px] text-muted">Today <span className="font-semibold text-ink tabular-nums">{formatMoney(page.today_cents)}</span></p>}
      </div>
      {kids.length > 1 && (
        <Segmented label="Kid" value={kid} onChange={setKid}
          options={[['all', 'All'], ...kids.map((k) => [k.membership_id, k.display_name])]} />
      )}
      <ErrorText error={error} />
      {!page ? <div className="grid place-items-center py-10"><Spinner /></div>
        : page.items.length === 0 ? <EmptyState pose="saving" title="No sales yet" body="Sales from the shop and the register show up here." />
          : (
            <>
              <ul className="divide-y divide-divider">
                {page.items.map((s) => (
                  <SaleRow key={s.sale_id} sale={s} onClick={() => setOpen(s)}
                    sub={`${s.kid.display_name} · ${s.status === 'refunded' ? statusLabel(s) : methodLabel(s)} · ${relative(s.paid_at)}`} />
                ))}
              </ul>
              {page.hasMore && <div className="text-center"><Button variant="ghost" onClick={more}>Show more</Button></div>}
            </>
          )}
      {open && <SaleModal sale={open} onClose={() => setOpen(null)} />}
    </Card>
  );
}
