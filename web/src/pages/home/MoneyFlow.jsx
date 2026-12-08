import { useMemo, useState } from 'react';
import { Avatar, ErrorText, Field, Modal } from '../../components/ui.jsx';
import { CentsDisplayInput, PaymentCelebration, SlideToPay } from '../../components/Motion.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

const EMOJI = ['🍕', '🎮', '🎬', '🧋', '🎁', '🙏', '💸', '⚽️'];

const COPY = {
  pay: { title: 'Pay', verb: 'Pay', busy: 'Sending…', done: 'Sent', tone: 'accent', icon: 'arrow' },
  send: { title: 'Send money', verb: 'Send', busy: 'Sending…', done: 'Sent', tone: 'accent', icon: 'arrow' },
  request: { title: 'Request', verb: 'Request', busy: 'Requesting…', done: 'Requested', tone: 'accent', icon: 'send' },
  charge: { title: 'Charge a kid', verb: 'Charge', busy: 'Charging…', done: 'Charged', tone: 'caramel', icon: 'zap' },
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
  const [cents, setCents] = useState(0);
  const [memo, setMemo] = useState('');
  const [receipt, setReceipt] = useState(null);
  const { run, busy, error } = useAction();

  const target = people.find((p) => p.membership_id === to);
  const key = useMemo(() => newIdempotencyKey(), [to, cents, memo]); // eslint-disable-line react-hooks/exhaustive-deps
  const overBalance = mode === 'pay' && me.role === 'kid' && cents > (home.balances.cash_cents ?? 0);
  const ready = Boolean(target && cents > 0 && !overBalance);

  function execute() {
    if (!ready) return;
    return run(async () => {
      const note = memo.trim() || null;
      const base = { family_id: familyId, amount_cents: cents, memo: note, idempotency_key: key };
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
      setReceipt({ cents, name: target.display_name, memo: note });
      refresh();
    });
  }

  function submit(e) {
    e.preventDefault();
    execute();
  }

  if (receipt) {
    const subtitle = mode === 'request'
      ? `Asked ${receipt.name}. They'll get a notification.`
      : mode === 'charge'
        ? `Charged ${receipt.name}.`
        : `Paid to ${receipt.name}.`;
    return (
      <Modal open onClose={onClose} title={copy.done}>
        <PaymentCelebration
          amountCents={receipt.cents}
          subtitle={subtitle}
          memo={receipt.memo}
          fromName={mode === 'charge' ? receipt.name : me.display_name}
          toName={mode === 'charge' ? me.display_name : receipt.name}
          variant={mode === 'request' ? 'request' : 'pay'}
          onDone={onClose}
        />
      </Modal>
    );
  }

  const slideLabel = !target
    ? 'Pick someone first'
    : cents <= 0
      ? 'Enter an amount'
      : `Slide to ${copy.verb.toLowerCase()} ${target.display_name} ${formatMoney(cents)}`;

  return (
    <Modal open onClose={onClose} title={copy.title}>
      <form onSubmit={submit} className="flex flex-col gap-5">
        <Field label={mode === 'request' ? 'From' : mode === 'charge' ? 'Kid' : 'To'}>
          {people.length === 0 ? (
            <p className="text-[15px] text-muted">No one to {copy.verb.toLowerCase()} yet. Add a kid from the Kids page.</p>
          ) : (
            <div className="flex flex-wrap gap-2">
              {people.map((p) => {
                const active = to === p.membership_id;
                return (
                  <button key={p.membership_id} type="button" onClick={() => setTo(p.membership_id)} aria-pressed={active}
                    className={`flex items-center gap-2 rounded-full py-1.5 pr-4 pl-1.5 text-[15px] font-semibold transition active:scale-95 ${
                      active ? 'bg-accent text-white ring-2 ring-accent-text/40' : 'bg-surface-2 hover:bg-surface-3'
                    }`}>
                    <Avatar name={p.display_name} size={30} />
                    <span>{p.display_name}</span>
                    <span className={active ? 'text-white/75' : 'text-muted'}>${p.handle}</span>
                  </button>
                );
              })}
            </div>
          )}
        </Field>

        <CentsDisplayInput
          cents={cents}
          onChange={setCents}
          overLimit={overBalance}
          autoFocus={!!target}
          hint={me.role === 'kid' && mode === 'pay' ? `You have ${formatMoney(home.balances.cash_cents)}` : undefined}
        />

        <Field label="Note">
          <input className="field" value={memo} onChange={(e) => setMemo(e.target.value)} maxLength={140}
            placeholder={mode === 'charge' ? 'What for?' : 'Pizza Friday 🍕'} />
          <div className="flex flex-wrap gap-1">
            {EMOJI.map((em) => (
              <button key={em} type="button" onClick={() => setMemo((m) => (m + ' ' + em).trim().slice(0, 140))}
                className="grid size-9 place-items-center rounded-full text-[18px] transition hover:bg-surface-2 active:scale-90"
                aria-label={`Add ${em}`}>{em}</button>
            ))}
          </div>
        </Field>

        <ErrorText error={error} />

        <SlideToPay
          label={slideLabel}
          busyLabel={copy.busy}
          tone={copy.tone}
          icon={copy.icon}
          busy={busy}
          disabled={!ready}
          onConfirm={execute}
        />
      </form>
    </Modal>
  );
}
