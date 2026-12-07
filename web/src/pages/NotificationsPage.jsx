import { useEffect, useState } from 'react';
import { Bell } from 'lucide-react';
import { useFamily } from '../state/FamilyProvider.jsx';
import { Button, Card, EmptyState, ErrorText, Spinner } from '../components/ui.jsx';
import { rpc } from '../lib/api.js';
import { relative } from '../lib/dates.js';

const PAGE = 50;

export default function NotificationsPage() {
  const { familyId, version, refresh } = useFamily();
  const [items, setItems] = useState(null);
  const [hasMore, setHasMore] = useState(false);
  const [error, setError] = useState(null);

  // Opening the page (or a new notification arriving) marks everything shown as read.
  useEffect(() => {
    let live = true;
    rpc('notifications', { family_id: familyId, limit: PAGE }).then((page) => {
      if (!live) return;
      setItems(page.items);
      setHasMore(page.items.length === PAGE);
      if (page.items.some((n) => !n.read)) {
        rpc('mark_notifications_read', { family_id: familyId, up_to: page.items[0].created_at }).then(refresh, () => {});
      }
    }, (err) => live && setError(err));
    return () => { live = false; };
  }, [familyId, version]); // eslint-disable-line react-hooks/exhaustive-deps

  async function more() {
    const page = await rpc('notifications', { family_id: familyId, before_seq: items.at(-1).seq, limit: PAGE });
    setItems((x) => [...x, ...page.items]);
    setHasMore(page.items.length === PAGE);
  }

  return (
    <div className="flex flex-col gap-6">
      <h1 className="display text-[32px] lg:text-[36px]">Alerts</h1>
      <ErrorText error={error} />
      {!items ? (!error && <div className="grid place-items-center py-24"><Spinner /></div>) : (
        <Card className="overflow-hidden p-0">
          {items.length === 0 ? <EmptyState title="All quiet" body="Payments, requests, chores and allowance show up here." /> : (
            <ul className="divide-y divide-divider px-5">
              {items.map((n) => (
                <li key={n.id} className="flex items-start gap-3.5 py-3.5">
                  <span className="relative mt-0.5 grid size-[38px] shrink-0 place-items-center rounded-field border border-line bg-surface-2 text-muted">
                    <Bell className="size-[17px]" />
                    {!n.read && <span className="absolute -top-1 -right-1 size-2.5 rounded-full border-2 border-surface bg-accent" aria-label="New" />}
                  </span>
                  <div className="min-w-0 flex-1">
                    <p className="text-[15px] font-semibold text-ink">{n.title}</p>
                    <p className="text-[14px] text-muted">{n.body}</p>
                  </div>
                  <span className="shrink-0 text-[12px] text-muted">{relative(n.created_at)}</span>
                </li>
              ))}
            </ul>
          )}
          {hasMore && <div className="border-t border-divider py-3 text-center"><Button variant="ghost" onClick={more}>Show more</Button></div>}
        </Card>
      )}
    </div>
  );
}
