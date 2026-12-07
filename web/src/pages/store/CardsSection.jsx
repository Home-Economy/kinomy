import { useState } from 'react';
import { CreditCard, Snowflake } from 'lucide-react';
import { AmountInput, Button, Card, EmptyState, ErrorText, Modal, Toggle } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { centsToInput, formatMoney, parseCents } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** NFC cards: limits, freeze, remove. Cards are added from the iPhone app. */
export default function CardsSection({ cards, onChanged }) {
  const [editing, setEditing] = useState(null);
  return (
    <Card>
      <h2 className="section-label mb-1">Cards</h2>
      {cards.length === 0 ? (
        <EmptyState pose="card" title="No cards yet"
          body="Kids can tap an NFC card or sticker on your iPhone to pay. Add cards from the iPhone app: Store → Cards." />
      ) : (
        <ul className="divide-y divide-divider">
          {cards.map((c) => (
            <li key={c.card_id}>
              <button type="button" onClick={() => setEditing(c)}
                className="-mx-2 flex w-[calc(100%+1rem)] items-center gap-3 rounded-field px-2 py-3 text-left transition hover:bg-surface-2">
                <span className={`grid size-[38px] place-items-center rounded-field border border-line bg-surface-2 ${c.frozen ? 'text-caramel' : 'text-muted'}`}>
                  {c.frozen ? <Snowflake className="size-[17px]" /> : <CreditCard className="size-[17px]" />}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block truncate text-[16px] font-semibold">{c.kid.display_name}</span>
                  <span className="block text-[14px] text-muted">•••• {c.uid_last4}{c.frozen ? ' · Frozen' : ''}</span>
                </span>
                <span className="text-[15px] text-muted"><span className="font-semibold text-ink tabular-nums">{formatMoney(c.per_tap_cap_cents)}</span> a tap</span>
              </button>
            </li>
          ))}
        </ul>
      )}
      {editing && <CardModal card={editing} onClose={() => setEditing(null)} onChanged={() => { setEditing(null); onChanged(); }} />}
    </Card>
  );
}

function CardModal({ card, onClose, onChanged }) {
  const { familyId } = useFamily();
  const [cap, setCap] = useState(centsToInput(card.per_tap_cap_cents));
  const [frozen, setFrozen] = useState(card.frozen);
  const [confirmRemove, setConfirmRemove] = useState(false);
  const { run, busy, error } = useAction();
  const cents = parseCents(cap);

  const save = () => run(async () => {
    await rpc('update_store_card', { family_id: familyId, card_id: card.card_id, per_tap_cap_cents: cents, frozen });
    onChanged();
  });
  const remove = () => run(async () => {
    await rpc('remove_store_card', { family_id: familyId, card_id: card.card_id });
    onChanged();
  });

  return (
    <Modal open onClose={onClose} title={`${card.kid.display_name}'s card`}>
      <div className="flex flex-col gap-5">
        <p className="text-[15px] text-muted">•••• {card.uid_last4}</p>
        <AmountInput label="Limit per tap" value={cap} onChange={setCap} hint="A tap needs no PIN, so keep this small." />
        <Toggle label="Frozen" checked={frozen} onChange={setFrozen} />
        <ErrorText error={error} />
        <Button busy={busy} disabled={!(cents > 0)} onClick={save}>Save</Button>
        {confirmRemove
          ? <Button variant="danger" busy={busy} onClick={remove}>Remove this card for good</Button>
          : <Button variant="ghost" onClick={() => setConfirmRemove(true)}>Remove card</Button>}
      </div>
    </Modal>
  );
}
