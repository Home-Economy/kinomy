import { useMemo, useState } from 'react';
import { CircleCheck } from 'lucide-react';
import { AmountInput, Avatar, Button, ErrorText, Field, Modal } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney, parseCents } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

const EMOJI = ['🍕', '🎮', '🎬', '🧋', '🎁', '🙏', '💸', '⚽️'];

const COPY = {
  pay: { title: 'Pay', verb: 'Pay', done: 'Sent' },
  send: { title: 'Send money', verb: 'Send', done: 'Sent' },
  request: { title: 'Request', verb: 'Request', done: 'Requested' },
  charge: { title: 'Charge a kid', verb: 'Charge', done: 'Charged' },
};

/**
 * Pay / Request / Send / Charge. Pay, Send and Charge need the PIN; a request
 * doesn't (the other person approves with theirs). One idempotency key per
 * set of inputs, so a retry never double-charges and an edit is a new intent.
 */
export default function MoneyFlow({ mode, onClose, initialTo }) {
  const { home, familyId, refresh } = useFamily();
  const askPin = usePin();
  const copy = COPY[mode];
  const me = home.me;

  const people = useMemo(() => home.members.filter((m) => {
    if (m.membership_id === me.membership_id) return false;
    if (mode === 'send' || mode === 'charge') return m.role === 'kid';
    if (me.role === 'parent') return m.role === 'kid';
    return true;
  }), [home.members, me, mode]);

  const [to, setTo] = useState(initialTo ?? (people.length === 1 ? people[0].membership_id : null));
  const [amount, setAmount] = useState('');
  const [memo, setMemo] = useState('');
  const [receipt, setReceipt] = useState(null);
  const { run, busy, error } = useAction();

  const cents = parseCents(amount);
  const target = people.find((p) => p.membership_id === to);
  const key = useMemo(() => newIdempotencyKey(), [to, cents, memo]); // eslint-disable-line react-hooks/exhaustive-deps
  const overBalance = mode === 'pay' && me.role === 'kid' && cents > (home.balances.cash_cents ?? 0);
  const ready = target && cents > 0 && !overBalance;

  function submit(e) {
    e.preventDefault();
    if (!ready) return;
    run(async () => {
      const base = { family_id: familyId, amount_cents: cents, memo: memo.trim() || null, idempotency_key: key };
      let result;
      if (mode === 'request') {
        result = await rpc('request_money', { ...base, from_membership_id: to });
      } else {
        const subtitle = `${copy.verb} ${formatMoney(cents)} ${mode === 'charge' ? 'from' : 'to'} ${target.display_name}`;
        result = await askPin((pin) => mode === 'charge'
          ? rpc('charge', { ...base, kid_membership_id: to, pin })
          : rpc('pay', { ...base, to_membership_id: to, pin }), { subtitle });
        if (!result) return; // canceled
      }
      setReceipt({ cents, name: target.display_name });
      refresh();
    });
  }

  if (receipt) {
    return (
      <Modal open onClose={onClose} title={copy.done}>
        <div className="flex flex-col items-center gap-4 py-4 text-center">
          <CircleCheck className="animate-pop size-16 text-gain" />
          <p className="display text-[44px] tabular-nums">{formatMoney(receipt.cents)}</p>
          <p className="text-[16px] text-muted">
            {mode === 'request' ? `Asked ${receipt.name}. They'll get a notification.`
              : mode === 'charge' ? `Charged ${receipt.name}.` : `To ${receipt.name}.`}
          </p>
          <Button className="mt-2 w-full" onClick={onClose}>Done</Button>
        </div>
      </Modal>
    );
  }

  return (
    <Modal open onClose={onClose} title={copy.title}>
      <form onSubmit={submit} className="flex flex-col gap-5">
        <Field label={mode === 'request' ? 'From' : mode === 'charge' ? 'Kid' : 'To'}>
          {people.length === 0 ? (
            <p className="text-[15px] text-muted">No one to {copy.verb.toLowerCase()} yet. Add a kid from the Kids page.</p>
          ) : (
            <div className="flex flex-wrap gap-2">
              {people.map((p) => (
                <button key={p.membership_id} type="button" onClick={() => setTo(p.membership_id)} aria-pressed={to === p.membership_id}
                  className={`flex items-center gap-2 rounded-full py-1.5 pr-4 pl-1.5 text-[15px] font-semibold transition ${to === p.membership_id ? 'bg-accent text-white' : 'bg-surface-2 hover:bg-[#2c3449]'}`}>
                  <Avatar name={p.display_name} size={30} />
                  <span>{p.display_name}</span>
                  <span className={to === p.membership_id ? 'text-white/70' : 'text-muted'}>${p.handle}</span>
                </button>
              ))}
            </div>
          )}
        </Field>
        <AmountInput value={amount} onChange={setAmount} autoFocus={!!target}
          hint={me.role === 'kid' && mode === 'pay' ? `You have ${formatMoney(home.balances.cash_cents)}` : undefined} />
        <Field label="Note">
          <input className="field" value={memo} onChange={(e) => setMemo(e.target.value)} maxLength={140}
            placeholder={mode === 'charge' ? 'What for?' : 'Pizza Friday 🍕'} />
          <div className="flex flex-wrap gap-1">
            {EMOJI.map((em) => (
              <button key={em} type="button" onClick={() => setMemo((m) => (m + ' ' + em).trim().slice(0, 140))}
                className="grid size-9 place-items-center rounded-full text-[18px] hover:bg-surface-2" aria-label={`Add ${em}`}>{em}</button>
            ))}
          </div>
        </Field>
        {overBalance && <p className="text-[15px] font-medium text-loss">That&rsquo;s more than you have.</p>}
        <ErrorText error={error} />
        <Button type="submit" busy={busy} disabled={!ready}>
          {copy.verb}{cents > 0 ? ` ${formatMoney(cents)}` : ''}
        </Button>
      </form>
    </Modal>
  );
}
