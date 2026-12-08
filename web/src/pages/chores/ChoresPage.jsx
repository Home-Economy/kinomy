import { useCallback, useEffect, useState } from 'react';
import { Archive, BadgeCheck, Camera, ClipboardCheck, Plus, Repeat } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, Card, EmptyState, ErrorText, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { getCached, setCached } from '../../lib/cache.js';
import { formatMoney } from '../../lib/money.js';
import { WEEKDAYS, plainDate, relative, shortDateTime } from '../../lib/dates.js';
import CreateChoreModal from './CreateChoreModal.jsx';
import SubmitChoreModal from './SubmitChoreModal.jsx';
import ReviewChoreModal from './ReviewChoreModal.jsx';

const ACTIVE = ['open', 'claimed', 'sent_back'];

const STATUS = {
  open: ['Open', 'bg-surface-2 text-muted'],
  claimed: ['Claimed', 'bg-accent/20 text-accent-text'],
  sent_back: ['Sent back', 'bg-caramel/20 text-caramel'],
  submitted: ['Waiting for review', 'bg-accent/20 text-accent-text'],
  approved: ['Paid', 'bg-gain/15 text-gain'],
  expired: ['Missed', 'bg-loss/15 text-loss'],
  canceled: ['Canceled', 'bg-surface-2 text-muted'],
};

export default function ChoresPage() {
  const { familyId, isParent, home, versions } = useFamily();
  const cacheKey = familyId ? `chores:${familyId}` : null;
  const cached = cacheKey ? getCached(cacheKey) : undefined;
  const [state, setState] = useState(() => (cached ? { familyId, data: cached } : { familyId, data: null }));
  const [error, setError] = useState(null);
  const [creating, setCreating] = useState(false);
  const [submitting, setSubmitting] = useState(null);
  const [reviewing, setReviewing] = useState(null);

  const data = state.familyId === familyId ? state.data : (cached ?? null);

  const load = useCallback(() => rpc('chores', { family_id: familyId }).then((d) => {
    if (cacheKey) setCached(cacheKey, d);
    setState({ familyId, data: d });
    setError(null);
  }, setError), [familyId, cacheKey]);
  useEffect(() => { load(); }, [load, versions.home]);

  if (!data) return error ? <ErrorText error={error} /> : <div className="grid place-items-center py-24"><Spinner /></div>;

  const myId = home?.me.membership_id;
  const occ = data.occurrences;
  const sections = isParent
    ? [
      ['To review', occ.filter((o) => o.status === 'submitted')],
      ['Today and upcoming', occ.filter((o) => ACTIVE.includes(o.status))],
      ['Recent', occ.filter((o) => ['approved', 'expired'].includes(o.status))],
    ]
    : [
      ['Your chores', occ.filter((o) => ACTIVE.includes(o.status) && o.assignee?.membership_id === myId)],
      ['Up for grabs', occ.filter((o) => o.status === 'open' && !o.assignee)],
      ['Waiting for review', occ.filter((o) => o.status === 'submitted' && o.assignee?.membership_id === myId)],
      ['Recent', occ.filter((o) => ['approved', 'expired'].includes(o.status) && o.assignee?.membership_id === myId)],
    ];
  const anything = sections.some(([, list]) => list.length);

  async function claim(o) {
    setError(null);
    try { await rpc('claim_chore', { family_id: familyId, occurrence_id: o.occurrence_id }); await load(); } catch (err) { setError(err); load(); }
  }

  async function archive(t) {
    if (!confirm(`Stop "${t.title}"? Open copies of it are canceled; paid ones stay in the history.`)) return;
    setError(null);
    try { await rpc('archive_chore', { family_id: familyId, chore_id: t.chore_id }); await load(); } catch (err) { setError(err); }
  }

  function action(o) {
    if (isParent) {
      return o.status === 'submitted' ? <Button className="h-10 px-4 text-[15px]" onClick={() => setReviewing(o)}>Review</Button> : null;
    }
    if (o.status === 'open' && !o.assignee) return <Button variant="secondary" className="h-10 px-4 text-[15px]" onClick={() => claim(o)}>Claim</Button>;
    if (ACTIVE.includes(o.status) && o.assignee?.membership_id === myId) {
      return <Button className="h-10 px-4 text-[15px]" onClick={() => setSubmitting(o)}>Done</Button>;
    }
    return null;
  }

  return (
    <div className="flex flex-col gap-6">
      <div className="flex items-center justify-between gap-4">
        <h1 className="display text-[34px] lg:text-[40px]">Chores</h1>
        {isParent && <Button onClick={() => setCreating(true)}><Plus className="size-5" /> New chore</Button>}
      </div>
      <ErrorText error={error} />

      {!anything && (
        <Card>
          <EmptyState pose="chores" title={isParent ? 'No chores yet' : 'Nothing to do right now'}
            body={isParent ? 'Post one, and your kids can claim it, do it and get paid when you approve.' : 'When a parent posts a chore, it shows up here.'} />
        </Card>
      )}

      {sections.map(([title, list]) => list.length > 0 && (
        <Card key={title}>
          <h2 className="section-label mb-1">{title} <span className="text-muted/60">{list.length}</span></h2>
          <ul className="divide-y divide-divider">
            {list.map((o) => (
              <li key={o.occurrence_id} className="flex items-center gap-3 py-3">
                {isParent && o.assignee ? (
                  <Avatar name={o.assignee.display_name} />
                ) : (
                  <span aria-hidden className={`grid size-10 shrink-0 place-items-center rounded-full ${o.status === 'approved' ? 'bg-gain/15 text-gain' : 'bg-accent/20 text-accent-text'}`}>
                    {o.status === 'approved' ? <BadgeCheck className="size-[18px]" /> : <ClipboardCheck className="size-[18px]" />}
                  </span>
                )}
                <div className="min-w-0 flex-1">
                  <p className="flex items-center gap-2 text-[16px] font-semibold">
                    <span className="truncate">{o.title}</span>
                    {o.has_photo && <Camera className="size-4 shrink-0 text-muted" aria-label="Has photo" />}
                  </p>
                  <p className="truncate text-[14px] text-muted">
                    {formatMoney(o.price_cents)}
                    {isParent && ` · ${o.assignee?.display_name ?? 'Anyone'}`}
                    {o.due_at ? ` · due ${shortDateTime(o.due_at)}` : ` · ${plainDate(o.for_date)}`}
                    {o.status === 'submitted' && o.submitted_at ? ` · done ${relative(o.submitted_at)}` : ''}
                  </p>
                  {o.status === 'sent_back' && o.review_note && <p className="mt-1 text-[14px] text-caramel">&ldquo;{o.review_note}&rdquo;</p>}
                </div>
                <StatusPill status={o.status} />
                {action(o)}
              </li>
            ))}
          </ul>
        </Card>
      ))}

      {isParent && data.templates.length > 0 && (
        <Card>
          <h2 className="section-label mb-1">All chores</h2>
          <ul className="divide-y divide-divider">
            {data.templates.map((t) => (
              <li key={t.chore_id} className="flex items-center gap-3 py-3">
                <span className="grid size-10 shrink-0 place-items-center rounded-full bg-surface-2 text-muted"><Repeat className="size-[18px]" /></span>
                <div className="min-w-0 flex-1">
                  <p className="truncate text-[16px] font-semibold">{t.title}</p>
                  <p className="truncate text-[14px] text-muted">{formatMoney(t.price_cents)} · {t.assignee?.display_name ?? 'Anyone'} · {schedule(t)}</p>
                </div>
                <button type="button" onClick={() => archive(t)} aria-label={`Stop ${t.title}`} title="Stop this chore"
                  className="grid size-10 place-items-center rounded-full text-muted hover:bg-surface-2 hover:text-ink"><Archive className="size-[18px]" /></button>
              </li>
            ))}
          </ul>
        </Card>
      )}

      {creating && <CreateChoreModal onClose={() => setCreating(false)} onCreated={load} />}
      {submitting && <SubmitChoreModal chore={submitting} onClose={() => setSubmitting(null)} onDone={load} />}
      {reviewing && <ReviewChoreModal chore={reviewing} onClose={() => setReviewing(null)} onDone={load} />}
    </div>
  );
}

function StatusPill({ status }) {
  const [label, cls] = STATUS[status] ?? [status, 'bg-surface-2 text-muted'];
  return <span className={`hidden shrink-0 whitespace-nowrap rounded-full px-2.5 py-1 text-[12px] font-semibold sm:inline ${cls}`}>{label}</span>;
}

function schedule(t) {
  if (t.repeat === 'daily') return 'Every day';
  if (t.repeat === 'weekly') return (t.days_of_week ?? []).map((d) => WEEKDAYS[d].slice(0, 3)).join(', ');
  return t.due_on ? `Once, ${plainDate(t.due_on)}` : 'Once';
}
