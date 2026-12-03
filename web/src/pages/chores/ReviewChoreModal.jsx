import { useState } from 'react';
import { Button, ErrorText, Field, Modal } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import ChorePhoto from './ChorePhoto.jsx';

/** Parent approves (pays, PIN) or sends a chore back with a note. */
export default function ReviewChoreModal({ chore, onClose, onDone }) {
  const { familyId } = useFamily();
  const askPin = usePin();
  const [sendingBack, setSendingBack] = useState(false);
  const [note, setNote] = useState('');
  const { run, busy, error } = useAction();
  const [key] = useState(newIdempotencyKey);
  const name = chore.assignee?.display_name ?? 'Your kid';

  const approve = () => run(async () => {
    const r = await askPin((pin) => rpc('approve_chore', { family_id: familyId, occurrence_id: chore.occurrence_id, pin, idempotency_key: key }),
      { subtitle: `Pay ${name} ${formatMoney(chore.price_cents)}` });
    if (!r) return;
    onDone();
    onClose();
  });

  const sendBack = (e) => {
    e.preventDefault();
    run(async () => {
      await rpc('send_back_chore', { family_id: familyId, occurrence_id: chore.occurrence_id, note: note.trim() || null });
      onDone();
      onClose();
    });
  };

  return (
    <Modal open onClose={onClose} title="Review chore" wide={chore.has_photo}>
      <div className="flex flex-col gap-5">
        <div>
          <p className="text-[20px] font-semibold">{chore.title}</p>
          <p className="text-[15px] text-muted">
            {name} · {formatMoney(chore.price_cents)}{chore.submitted_at ? ` · done ${relative(chore.submitted_at)}` : ''}
          </p>
        </div>
        {chore.has_photo && <ChorePhoto familyId={familyId} occurrenceId={chore.occurrence_id} className="aspect-[4/3] w-full" />}
        {chore.submit_note && <p className="rounded-field bg-surface-2 px-4 py-3 text-[15px]">&ldquo;{chore.submit_note}&rdquo;</p>}
        <ErrorText error={error} />
        {sendingBack ? (
          <form onSubmit={sendBack} className="flex flex-col gap-4">
            <Field label="What needs fixing?">
              <input className="field" autoFocus value={note} onChange={(e) => setNote(e.target.value)} maxLength={140} placeholder="The cups are still in the sink" />
            </Field>
            <Button type="submit" busy={busy} variant="danger">Send back</Button>
            <Button variant="ghost" onClick={() => setSendingBack(false)}>Cancel</Button>
          </form>
        ) : (
          <div className="grid grid-cols-2 gap-3">
            <Button variant="secondary" onClick={() => setSendingBack(true)}>Send back</Button>
            <Button onClick={approve} busy={busy}>Approve &amp; pay</Button>
          </div>
        )}
      </div>
    </Modal>
  );
}
