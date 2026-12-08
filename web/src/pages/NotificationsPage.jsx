import { useEffect, useState } from 'react';
import { Bell } from 'lucide-react';
import { useFamily } from '../state/FamilyProvider.jsx';
import { Button, Card, EmptyState, ErrorText, Spinner } from '../components/ui.jsx';
import { rpc } from '../lib/api.js';
import { getCached, setCached } from '../lib/cache.js';
import { relative } from '../lib/dates.js';

const PAGE = 50;

export default function NotificationsPage() {
  const { familyId, versions, refresh } = useFamily();
  const cacheKey = familyId ? `notifications:${familyId}` : null;
  const cached = cacheKey ? getCached(cacheKey) : undefined;
  const [state, setState] = useState(() => (cached ? { familyId, ...cached } : { familyId, items: null, hasMore: false }));
  const [error, setError] = useState(null);

  const items = state.familyId === familyId ? state.items : (cached?.items ?? null);
  const hasMore = state.familyId === familyId ? state.hasMore : (cached?.hasMore ?? false);

  // Opening the page (or a new notification arriving) marks everything shown as read.
  useEffect(() => {
    let live = true;
    rpc('notifications', { family_id: familyId, limit: PAGE }).then((page) => {
      const next = { items: page.items, hasMore: page.items.length === PAGE };
      if (cacheKey) setCached(cacheKey, next);
      if (!live) return;
      setState({ familyId, ...next });
      if (page.items.some((n) => !n.read)) {
        rpc('mark_notifications_read', { family_id: familyId, up_to: page.items[0].created_at }).then(refresh, () => {});
      }
    }, (err) => live && setError(err));
    return () => { live = false; };
  }, [familyId, cacheKey, versions.notifications]); // eslint-disable-line react-hooks/exhaustive-deps

  async function more() {
    const page = await rpc('notifications', { family_id: familyId, before_seq: items.at(-1).seq, limit: PAGE });
    setState((cur) => {
      const next = { items: [...(cur.items ?? []), ...page.items], hasMore: page.items.length === PAGE };
      if (cacheKey) setCached(cacheKey, next);
      return { familyId, ...next };
    });
  }

  return (
    <div className="flex flex-col gap-6">
      <h1 className="display text-[34px] lg:text-[40px]">Alerts</h1>
      <ErrorText error={error} />
      {!items ? (!error && <div className="grid place-items-center py-24"><Spinner /></div>) : (
        <Card>
          {items.length === 0 ? <EmptyState title="All quiet" body="Payments, requests, chores and allowance show up here." /> : (
            <ul className="divide-y divide-divider">
              {items.map((n) => (
                <li key={n.id} className="flex items-start gap-3 py-3">
                  <span className="relative mt-0.5 grid size-10 shrink-0 place-items-center rounded-full bg-accent/20 text-accent-text">
                    <Bell className="size-[18px]" />
                    {!n.read && <span className="absolute -top-0.5 -right-0.5 size-3 rounded-full border-2 border-surface bg-accent" aria-label="New" />}
                  </span>
                  <div className="min-w-0 flex-1">
                    <p className="text-[16px] font-semibold">{n.title}</p>
                    <p className="text-[15px] text-muted">{n.body}</p>
                  </div>
                  <span className="shrink-0 text-[13px] text-muted">{relative(n.created_at)}</span>
                </li>
              ))}
            </ul>
          )}
          {hasMore && <div className="pt-3 text-center"><Button variant="ghost" onClick={more}>Show more</Button></div>}
        </Card>
      )}
    </div>
  );
}
