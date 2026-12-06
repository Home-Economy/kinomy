import { useMemo, useState } from 'react';
import { AmountInput, Button, ErrorText, Modal, Segmented } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney, formatRate, parseCents } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** Cash ↔ Savings. Into savings needs no PIN; taking it out does. */
export default function SavingsModal({ onClose }) {
  const { home, familyId, refresh } = useFamily();
  const askPin = usePin();
  const [direction, setDirection] = useState('in');
  const [amount, setAmount] = useState('');
  const { run, busy, error, setError } = useAction();
  const cash = home.balances.cash_cents ?? 0;
  const savings = home.balances.savings_cents ?? 0;
  const cents = parseCents(amount);
  const max = direction === 'in' ? cash : savings;
  const key = useMemo(() => newIdempotencyKey(), [direction, cents]); // eslint-disable-line react-hooks/exhaustive-deps
  const accrued = home.balances.interest_accrued_this_month ?? 0;

  function submit(e) {
    e.preventDefault();
    run(async () => {
      const base = { family_id: familyId, amount_cents: cents, idempotency_key: key };
      if (direction === 'in') await rpc('move_to_savings', base);
      else {
        const r = await askPin((pin) => rpc('move_from_savings', { ...base, pin }),
          { subtitle: `Move ${formatMoney(cents)} to Cash` });
        if (!r) return;
      }
      setAmount('');
      refresh();
    });
  }

  return (
    <Modal open onClose={onClose} title="Savings">
      <div className="flex flex-col gap-5">
        <div className="rounded-tile bg-[linear-gradient(135deg,#1d2e70,#161a26)] p-5">
          <p className="section-label">In savings</p>
          <p className="display mt-1 text-[44px] tabular-nums">{formatMoney(savings)}</p>
          <p className="mt-1 text-[14px] text-muted">
            Earns {formatRate(home.family.savings_rate_bps)} a year, paid monthly.
            {accrued > 0 && <> About {formatMoney(Math.floor(accrued))} earned so far this month.</>}
          </p>
        </div>
        <form onSubmit={submit} className="flex flex-col gap-4">
          <Segmented label="Direction" value={direction} onChange={(v) => { setDirection(v); setError(null); }}
            options={[['in', 'Cash → Savings'], ['out', 'Savings → Cash']]} />
          <AmountInput value={amount} onChange={setAmount} hint={`Available: ${formatMoney(max)}`} />
          <button type="button" className="-mt-2 self-start text-[14px] font-semibold text-accent-text" onClick={() => setAmount((max / 100).toFixed(2))}>
            Move all
          </button>
          <ErrorText error={error} />
          <Button type="submit" busy={busy} disabled={!(cents > 0) || cents > max}>
            {direction === 'in' ? 'Save' : 'Move to Cash'}{cents > 0 ? ` ${formatMoney(cents)}` : ''}
          </Button>
        </form>
      </div>
    </Modal>
  );
}
