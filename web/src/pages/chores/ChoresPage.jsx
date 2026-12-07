import { useCallback, useEffect, useState } from 'react';
import { Archive, Camera, CheckSquare, Plus, Repeat } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, Card, EmptyState, ErrorText, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { WEEKDAYS, plainDate, relative, shortDateTime } from '../../lib/dates.js';
import CreateChoreModal from './CreateChoreModal.jsx';
import SubmitChoreModal from './SubmitChoreModal.jsx';
import ReviewChoreModal from './ReviewChoreModal.jsx';

const ACTIVE = ['open', 'claimed', 'sent_back'];

const STATUS = {
  open: ['Open', 'bg-muted/70', 'text-muted'],
  claimed: ['Claimed', 'bg-accent-text', 'text-accent-text'],
  sent_back: ['Sent back', 'bg-caramel', 'text-caramel'],
  submitted: ['Waiting for review', 'bg-accent-text', 'text-accent-text'],
  approved: ['Paid', 'bg-gain', 'text-gain'],
  expired: ['Missed', 'bg-loss', 'text-loss'],
  canceled: ['Canceled', 'bg-muted/70', 'text-muted'],
};

export default function ChoresPage() {
  const { familyId, isParent, home, version } = useFamily();
  const [data, setData] = useState(null);
  const [error, setError] = useState(null);
  const [creating, setCreating] = useState(false);
  const [submitting, setSubmitting] = useState(null);
  const [reviewing, setReviewing] = useState(null);

  const load = useCallback(() => rpc('chores', { family_id: familyId }).then(setData, setError), [familyId]);
  useEffect(() => { load(); }, [load, version]);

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
      return o.status === 'submitted' ? <Button className="min-h-[36px] px-3.5 py-1.5 text-[14px]" onClick={() => setReviewing(o)}>Review</Button> : null;
    }
    if (o.status === 'open' && !o.assignee) return <Button variant="secondary" className="min-h-[36px] px-3.5 py-1.5 text-[14px]" onClick={() => claim(o)}>Claim</Button>;
    if (ACTIVE.includes(o.status) && o.assignee?.membership_id === myId) {
      return <Button className="min-h-[36px] px-3.5 py-1.5 text-[14px]" onClick={() => setSubmitting(o)}>Done</Button>;
    }
    return null;
  }

  return (
    <div className="flex flex-col gap-6">
      <header className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="display text-[32px] lg:text-[36px]">Chores</h1>
          <p className="mt-1 text-[14px] text-muted">
            {isParent ? 'Post chores, review finished ones, and pay on approval.' : 'Claim open chores and mark them done when you finish.'}
          </p>
        </div>
        {isParent && <Button onClick={() => setCreating(true)}><Plus className="size-4" /> New chore</Button>}
      </header>
      <ErrorText error={error} />

      {!anything && (
        <Card>
          <EmptyState pose="chores" title={isParent ? 'No chores yet' : 'Nothing to do right now'}
            body={isParent ? 'Post one, and your kids can claim it, do it and get paid when you approve.' : 'When a parent posts a chore, it shows up here.'} />
        </Card>
      )}

      {sections.map(([title, list]) => list.length > 0 && (
        <Card key={title} className="overflow-hidden p-0">
          <div className="flex items-center justify-between border-b border-divider px-5 py-3.5">
            <h2 className="section-label">{title}</h2>
            <span className="text-[12px] font-semibold tabular-nums text-muted">{list.length}</span>
          </div>
          <ul className="divide-y divide-divider px-5">
            {list.map((o) => {
              const btn = action(o);
              return (
                <li key={o.occurrence_id} className="flex items-center gap-3.5 py-3.5">
                  {isParent && o.assignee ? (
                    <Avatar name={o.assignee.display_name} size={38} />
                  ) : (
                    <span className="grid size-[38px] shrink-0 place-items-center rounded-field border border-line bg-surface-2 text-muted">
                      <CheckSquare className="size-[17px]" />
                    </span>
                  )}
                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-x-2.5 gap-y-0.5">
                      <p className="truncate text-[15px] font-semibold text-ink">{o.title}</p>
                      {o.has_photo && <Camera className="size-3.5 shrink-0 text-muted" aria-label="Has photo" />}
                      <StatusDot status={o.status} />
                    </div>
                    <p className="mt-0.5 truncate text-[13px] text-muted">
                      {isParent ? `${o.assignee?.display_name ?? 'Anyone'} · ` : ''}
                      {o.due_at ? `due ${shortDateTime(o.due_at)}` : plainDate(o.for_date)}
                      {o.status === 'submitted' && o.submitted_at ? ` · done ${relative(o.submitted_at)}` : ''}
                    </p>
                    {o.status === 'sent_back' && o.review_note && (
                      <p className="mt-1 text-[13px] text-caramel">&ldquo;{o.review_note}&rdquo;</p>
                    )}
                  </div>
                  <div className="flex shrink-0 items-center gap-3">
                    <span className={`text-[15px] font-semibold tabular-nums ${o.status === 'approved' ? 'text-gain' : 'text-ink'}`}>
                      {formatMoney(o.price_cents)}
                    </span>
                    {btn}
                  </div>
                </li>
              );
            })}
          </ul>
        </Card>
      ))}

      {isParent && data.templates.length > 0 && (
        <Card className="overflow-hidden p-0">
          <div className="flex items-center justify-between border-b border-divider px-5 py-3.5">
            <h2 className="section-label">All chores</h2>
            <span className="text-[12px] font-semibold tabular-nums text-muted">{data.templates.length}</span>
          </div>
          <ul className="divide-y divide-divider px-5">
            {data.templates.map((t) => (
              <li key={t.chore_id} className="flex items-center gap-3.5 py-3">
                <span className="grid size-[38px] shrink-0 place-items-center rounded-field border border-line bg-surface-2 text-muted">
                  <Repeat className="size-[17px]" />
                </span>
                <div className="min-w-0 flex-1">
                  <p className="truncate text-[15px] font-semibold text-ink">{t.title}</p>
                  <p className="truncate text-[13px] text-muted">{t.assignee?.display_name ?? 'Anyone'} · {schedule(t)}</p>
                </div>
                <span className="text-[15px] font-semibold tabular-nums text-ink">{formatMoney(t.price_cents)}</span>
                <button type="button" onClick={() => archive(t)} aria-label={`Stop ${t.title}`} title="Stop this chore"
                  className="grid size-9 place-items-center rounded-field text-muted transition hover:bg-surface-2 hover:text-ink">
                  <Archive className="size-[17px]" />
                </button>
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

function StatusDot({ status }) {
  const [label, dot, text] = STATUS[status] ?? [status, 'bg-muted/70', 'text-muted'];
  return (
    <span className={`inline-flex items-center gap-1.5 text-[12px] font-medium ${text}`}>
      <span aria-hidden className={`size-1.5 rounded-full ${dot}`} />
      {label}
    </span>
  );
}

function schedule(t) {
  if (t.repeat === 'daily') return 'Every day';
  if (t.repeat === 'weekly') return (t.days_of_week ?? []).map((d) => WEEKDAYS[d].slice(0, 3)).join(', ');
  return t.due_on ? `Once, ${plainDate(t.due_on)}` : 'Once';
}
