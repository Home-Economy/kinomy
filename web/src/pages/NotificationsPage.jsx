import { useEffect, useState } from 'react';
import { useFamily } from '../state/FamilyProvider.jsx';
import { Button, EmptyState, ErrorText, PageHeader, SkeletonRows } from '../components/ui.jsx';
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
      <PageHeader title="Alerts" subtitle="Payments, requests, chores and allowance, newest first." />
      <ErrorText error={error} />
      {!items ? (!error && <SkeletonRows rows={5} />) : items.length === 0 ? (
        <div className="rounded-lg border border-line bg-surface">
          <EmptyState pose="sleeping" title="All quiet" body="When money moves or a chore needs you, you’ll hear about it here." />
        </div>
      ) : (
        <div className="flex flex-col gap-3">
          <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
            {items.map((n) => (
              <li key={n.id} className={`grid grid-cols-[10px_minmax(0,1fr)_auto] items-start gap-x-3 px-5 py-3.5 ${n.read ? '' : 'bg-accent-soft/50'}`}>
                <span className={`mt-[7px] size-2 rounded-full ${n.read ? '' : 'bg-accent'}`} aria-label={n.read ? undefined : 'New'} />
                <div className="min-w-0">
                  <p className="text-[15px] font-semibold">{n.title}</p>
                  <p className="text-[14px] text-ink-2">{n.body}</p>
                </div>
                <time dateTime={n.created_at} className="shrink-0 pt-0.5 text-[12px] text-muted">{relative(n.created_at)}</time>
              </li>
            ))}
          </ul>
          {hasMore && <div className="text-center"><Button variant="quiet" size="sm" onClick={more}>Show earlier</Button></div>}
        </div>
      )}
    </div>
  );
}
