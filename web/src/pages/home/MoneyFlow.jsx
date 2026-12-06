import { useMemo, useState } from 'react';
import { Check } from 'lucide-react';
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
      setReceipt({ cents, name: target.display_name, memo: memo.trim() || null, at: new Date() });
      refresh();
    });
  }

  if (receipt) {
    // Shown only after the server confirmed the payment or request.
    const lines = [
      [mode === 'request' ? 'Asked' : mode === 'charge' ? 'Charged' : 'To', receipt.name],
      ...(receipt.memo ? [['Note', receipt.memo]] : []),
      ['When', receipt.at.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' })],
    ];
    return (
      <Modal open onClose={onClose} title={copy.done}>
        <div className="flex flex-col gap-5">
          <div className="receipt-edge rounded-t-md border border-b-0 border-line bg-bg px-5 pt-5 pb-7">
            <div className="flex flex-col items-center gap-2 text-center">
              <span className="animate-pop grid size-11 place-items-center rounded-full bg-gain-soft text-gain"><Check className="size-6" strokeWidth={2.5} /></span>
              <p className="money-display text-[40px]">{formatMoney(receipt.cents)}</p>
            </div>
            <ul className="mt-4 flex flex-col gap-1.5 border-t border-dashed border-line-strong pt-4 text-[14px]">
              {lines.map(([k, v]) => (
                <li key={k} className="flex items-baseline"><span className="text-muted">{k}</span><span className="leader" /><span className="truncate font-semibold">{v}</span></li>
              ))}
            </ul>
          </div>
          <p className="text-center text-[14px] text-muted">
            {mode === 'request' ? `${receipt.name} will get a notification to pay or decline.` : 'It’s in your activity now.'}
          </p>
          <Button size="lg" className="w-full" onClick={onClose}>Done</Button>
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
                  className={`flex items-center gap-2 rounded-md border py-1.5 pr-3.5 pl-1.5 text-[14px] font-semibold transition-colors ${to === p.membership_id ? 'border-accent bg-accent text-on-accent' : 'border-line bg-surface-2 hover:border-line-strong'}`}>
                  <Avatar name={p.display_name} size={28} />
                  <span>{p.display_name}</span>
                  <span className={`font-medium ${to === p.membership_id ? 'text-on-accent/75' : 'text-muted'}`}>${p.handle}</span>
                </button>
              ))}
            </div>
          )}
        </Field>
        <AmountInput large value={amount} onChange={setAmount} autoFocus={!!target}
          hint={me.role === 'kid' && mode === 'pay' ? `You have ${formatMoney(home.balances.cash_cents)}` : undefined} />
        <Field label="Note">
          <input className="field" value={memo} onChange={(e) => setMemo(e.target.value)} maxLength={140}
            placeholder={mode === 'charge' ? 'What for?' : 'Pizza Friday 🍕'} />
          <div className="flex flex-wrap gap-1">
            {EMOJI.map((em) => (
              <button key={em} type="button" onClick={() => setMemo((m) => (m + ' ' + em).trim().slice(0, 140))}
                className="grid size-9 place-items-center rounded-sm text-[18px] hover:bg-surface-2" aria-label={`Add ${em}`}>{em}</button>
            ))}
          </div>
        </Field>
        {overBalance && <p role="alert" className="text-[14px] font-medium text-loss">That&rsquo;s more than you have in Cash.</p>}
        <ErrorText error={error} />
        <Button type="submit" size="lg" busy={busy} disabled={!ready}>
          {copy.verb}{cents > 0 ? ` ${formatMoney(cents)}` : ''}
        </Button>
      </form>
    </Modal>
  );
}
