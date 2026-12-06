import { useEffect, useMemo, useState } from 'react';
import { Camera, X } from 'lucide-react';
import { Button, ErrorText, Field, Modal } from '../../components/ui.jsx';
import { api, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** Kid marks a chore done, with an optional photo and note. */
export default function SubmitChoreModal({ chore, onClose, onDone }) {
  const { familyId } = useFamily();
  const [file, setFile] = useState(null);
  const [note, setNote] = useState('');
  const { run, busy, error } = useAction();

  const preview = useMemo(() => (file ? URL.createObjectURL(file) : null), [file]);
  useEffect(() => () => { if (preview) URL.revokeObjectURL(preview); }, [preview]);

  function submit(e) {
    e.preventDefault();
    run(async () => {
      let photoPath = null;
      if (file) photoPath = (await api.uploadChorePhoto(familyId, chore.occurrence_id, file)).photo_path;
      await rpc('submit_chore', { family_id: familyId, occurrence_id: chore.occurrence_id, photo_path: photoPath, note: note.trim() || null });
      onDone();
      onClose();
    });
  }

  return (
    <Modal open onClose={onClose} title="Mark done">
      <form onSubmit={submit} className="flex flex-col gap-5">
        <div>
          <p className="text-[18px] font-semibold">{chore.title}</p>
          <p className="text-[15px] text-muted">A parent checks it, then you get {formatMoney(chore.price_cents)}.</p>
        </div>
        {chore.review_note && (
          <p className="rounded-field bg-caramel-soft px-4 py-3 text-[15px]"><b>Sent back:</b> {chore.review_note}</p>
        )}
        <Field label="Photo (optional)">
          {preview ? (
            <div className="relative">
              <img src={preview} alt="Your photo" className="max-h-64 w-full rounded-field object-cover" />
              <button type="button" onClick={() => setFile(null)} aria-label="Remove photo"
                className="absolute top-2 right-2 grid size-9 place-items-center rounded-full bg-black/60"><X className="size-5" /></button>
            </div>
          ) : (
            <span className="flex h-28 cursor-pointer items-center justify-center gap-2 rounded-field border-2 border-dashed border-surface-2 text-[15px] font-semibold text-muted hover:border-accent-text hover:text-ink">
              <Camera className="size-5" /> Add a photo
              <input type="file" accept="image/jpeg,image/png,image/webp" capture="environment" className="sr-only"
                onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
            </span>
          )}
        </Field>
        <Field label="Note (optional)">
          <input className="field" value={note} onChange={(e) => setNote(e.target.value)} maxLength={140} placeholder="All done!" />
        </Field>
        <ErrorText error={error} />
        <Button type="submit" busy={busy}>Send for review</Button>
      </form>
    </Modal>
  );
}
