import { useState } from 'react';
import { AmountInput, Button, ErrorText, Field, Modal, Segmented, TextInput, Toggle } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { parseCents } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { WEEKDAYS } from '../../lib/dates.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** Parent posts a chore: title, price, who (or anyone), how often, due. */
export default function CreateChoreModal({ onClose, onCreated }) {
  const { home, familyId } = useFamily();
  const kids = home.members.filter((m) => m.role === 'kid');
  const [title, setTitle] = useState('');
  const [amount, setAmount] = useState('');
  const [assignee, setAssignee] = useState('');
  const [repeat, setRepeat] = useState('once');
  const [days, setDays] = useState([]);
  const [hasDue, setHasDue] = useState(false);
  const [dueOn, setDueOn] = useState(() => new Date().toLocaleDateString('en-CA')); // YYYY-MM-DD, local
  const [dueTime, setDueTime] = useState('18:00');
  const { run, busy, error } = useAction();
  const cents = parseCents(amount);
  const valid = title.trim() && cents > 0 && (repeat !== 'weekly' || days.length > 0);

  function submit(e) {
    e.preventDefault();
    run(async () => {
      await rpc('create_chore', {
        family_id: familyId,
        title: title.trim(),
        price_cents: cents,
        repeat,
        days_of_week: repeat === 'weekly' ? [...days].sort() : null,
        assignee_id: assignee || null,
        due_on: hasDue && repeat === 'once' ? dueOn : null,
        due_time: hasDue ? dueTime : null,
      });
      onCreated();
      onClose();
    });
  }

  const toggleDay = (d) => setDays((ds) => (ds.includes(d) ? ds.filter((x) => x !== d) : [...ds, d]));

  return (
    <Modal open onClose={onClose} title="New chore">
      <form onSubmit={submit} className="flex flex-col gap-5">
        <TextInput label="What" value={title} onChange={(e) => setTitle(e.target.value)} placeholder="Empty the dishwasher" maxLength={60} autoFocus />
        <AmountInput label="Pays" value={amount} onChange={setAmount} />
        <Field label="Who">
          <select className="field appearance-none" value={assignee} onChange={(e) => setAssignee(e.target.value)}>
            <option value="">Anyone can claim</option>
            {kids.map((k) => <option key={k.membership_id} value={k.membership_id}>{k.display_name}</option>)}
          </select>
        </Field>
        <div className="flex flex-col gap-3">
          <span className="section-label">Repeats</span>
          <Segmented label="Repeats" value={repeat} onChange={setRepeat} options={[['once', 'Once'], ['daily', 'Daily'], ['weekly', 'Weekly']]} />
          {repeat === 'weekly' && (
            <div className="flex justify-between gap-1">
              {WEEKDAYS.map((name, d) => (
                <button key={d} type="button" onClick={() => toggleDay(d)} aria-pressed={days.includes(d)} aria-label={name}
                  className={`grid size-11 place-items-center rounded-full text-[15px] font-semibold transition ${days.includes(d) ? 'bg-accent text-white' : 'bg-surface-2 hover:bg-surface-3'}`}>
                  {name[0]}
                </button>
              ))}
            </div>
          )}
        </div>
        <Toggle label={repeat === 'once' ? 'Due date' : 'Due time'} checked={hasDue} onChange={setHasDue} />
        {hasDue && (
          <div className="flex gap-3">
            {repeat === 'once' && <input type="date" className="field" value={dueOn} onChange={(e) => setDueOn(e.target.value)} aria-label="Due date" />}
            <input type="time" className="field" value={dueTime} onChange={(e) => setDueTime(e.target.value)} aria-label="Due time" />
          </div>
        )}
        <ErrorText error={error} />
        <Button type="submit" busy={busy} disabled={!valid}>Post chore</Button>
      </form>
    </Modal>
  );
}
