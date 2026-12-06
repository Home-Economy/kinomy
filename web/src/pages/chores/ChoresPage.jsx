import { useCallback, useEffect, useState } from 'react';
import { Archive, Camera, Plus, Repeat } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, EmptyState, ErrorText, Glyph, Money, PageHeader, Section, SkeletonRows, Status } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { WEEKDAYS, plainDate, relative, shortDateTime } from '../../lib/dates.js';
import CreateChoreModal from './CreateChoreModal.jsx';
import SubmitChoreModal from './SubmitChoreModal.jsx';
import ReviewChoreModal from './ReviewChoreModal.jsx';

const ACTIVE = ['open', 'claimed', 'sent_back'];

const STATUS = {
  open: ['Open', 'neutral'],
  claimed: ['Claimed', 'info'],
  sent_back: ['Sent back', 'caramel'],
  submitted: ['Waiting for review', 'info'],
  approved: ['Paid', 'gain'],
  expired: ['Missed', 'loss'],
  canceled: ['Canceled', 'neutral'],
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

  if (!data) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader title="Chores" />
        {error ? <ErrorText error={error} /> : <SkeletonRows rows={4} />}
      </div>
    );
  }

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
      return o.status === 'submitted' ? <Button size="sm" onClick={() => setReviewing(o)}>Review</Button> : null;
    }
    if (o.status === 'open' && !o.assignee) return <Button variant="secondary" size="sm" onClick={() => claim(o)}>Claim</Button>;
    if (ACTIVE.includes(o.status) && o.assignee?.membership_id === myId) {
      return <Button size="sm" onClick={() => setSubmitting(o)}>Done</Button>;
    }
    return null;
  }

  return (
    <div className="flex flex-col gap-6">
      <PageHeader title="Chores"
        subtitle={isParent ? 'Post a chore with a price. Approve it when it’s done, and it pays out.' : 'Do the work, mark it done, get paid when a parent approves.'}
        action={isParent && <Button onClick={() => setCreating(true)}><Plus className="size-4" /> New chore</Button>} />
      <ErrorText error={error} />

      {!anything && (
        <div className="rounded-lg border border-line bg-surface">
          <EmptyState pose="chores" title={isParent ? 'No chores yet' : 'Nothing to do right now'}
            body={isParent ? 'Post one, and your kids can claim it, do it and get paid when you approve.' : 'No chores yet. When your family adds one, you’ll see it here.'}>
            {isParent && <Button onClick={() => setCreating(true)}><Plus className="size-4" /> Create a chore</Button>}
          </EmptyState>
        </div>
      )}

      {sections.map(([title, list]) => list.length > 0 && (
        <Section key={title} title={title} count={list.length} boxed>
          <ul className="divide-y divide-line px-5">
            {list.map((o) => (
              <li key={o.occurrence_id} className="grid grid-cols-[auto_minmax(0,1fr)_auto] items-center gap-x-3 gap-y-2 py-3.5 sm:grid-cols-[auto_minmax(0,1fr)_auto_auto] sm:gap-x-4">
                {isParent && o.assignee ? <Avatar name={o.assignee.display_name} size={36} /> : <Glyph icon={Repeat} />}
                <div className="min-w-0">
                  <p className="flex items-center gap-2 text-[15px] font-semibold">
                    <span className="truncate">{o.title}</span>
                    {o.has_photo && <Camera className="size-3.5 shrink-0 text-muted" aria-label="Has a photo" />}
                  </p>
                  <p className="truncate text-[13px] text-muted">
                    {isParent ? (o.assignee?.display_name ?? 'Anyone') : (o.assignee ? 'Yours' : 'Anyone can claim it')}
                    {o.due_at ? ` · due ${shortDateTime(o.due_at)}` : ` · ${plainDate(o.for_date)}`}
                    {o.status === 'submitted' && o.submitted_at ? ` · done ${relative(o.submitted_at)}` : ''}
                  </p>
                  {o.status === 'sent_back' && o.review_note && <p className="mt-1 text-[13px] text-caramel">&ldquo;{o.review_note}&rdquo;</p>}
                </div>
                <div className="flex flex-col items-end gap-0.5">
                  <Money cents={o.price_cents} className="text-[15px] font-semibold" />
                  <StatusPill status={o.status} />
                </div>
                {action(o) && <div className="col-span-3 flex justify-end sm:col-span-1">{action(o)}</div>}
              </li>
            ))}
          </ul>
        </Section>
      ))}

      {isParent && data.templates.length > 0 && (
        <Section title="All chores" count={data.templates.length} boxed>
          <ul className="divide-y divide-line px-5">
            {data.templates.map((t) => (
              <li key={t.chore_id} className="flex items-center gap-3 py-3">
                <Glyph icon={Repeat} />
                <div className="min-w-0 flex-1">
                  <p className="truncate text-[15px] font-semibold">{t.title}</p>
                  <p className="truncate text-[13px] text-muted">{t.assignee?.display_name ?? 'Anyone'} · {schedule(t)}</p>
                </div>
                <Money cents={t.price_cents} className="text-[15px] font-semibold text-ink-2" />
                <button type="button" onClick={() => archive(t)} aria-label={`Stop ${t.title}`} title="Stop this chore"
                  className="grid size-9 place-items-center rounded-md text-muted hover:bg-surface-2 hover:text-ink"><Archive className="size-4" /></button>
              </li>
            ))}
          </ul>
        </Section>
      )}

      {creating && <CreateChoreModal onClose={() => setCreating(false)} onCreated={load} />}
      {submitting && <SubmitChoreModal chore={submitting} onClose={() => setSubmitting(null)} onDone={load} />}
      {reviewing && <ReviewChoreModal chore={reviewing} onClose={() => setReviewing(null)} onDone={load} />}
    </div>
  );
}

function StatusPill({ status }) {
  const [label, tone] = STATUS[status] ?? [status, 'neutral'];
  return <Status tone={tone} className="text-[12px]">{label}</Status>;
}

function schedule(t) {
  if (t.repeat === 'daily') return 'Every day';
  if (t.repeat === 'weekly') return (t.days_of_week ?? []).map((d) => WEEKDAYS[d].slice(0, 3)).join(', ');
  return t.due_on ? `Once, ${plainDate(t.due_on)}` : 'Once';
}
