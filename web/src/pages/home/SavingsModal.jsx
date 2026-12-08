import { useMemo, useState } from 'react';
import { ErrorText, Modal, Segmented } from '../../components/ui.jsx';
import { AnimatedMoney, CentsDisplayInput, SlideToPay } from '../../components/Motion.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney, formatRate } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import BalanceGlow from '../../components/BalanceGlow.jsx';

/** Cash ↔ Savings. Into savings needs no PIN; taking it out does. */
export default function SavingsModal({ onClose }) {
  const { home, familyId, refresh } = useFamily();
  const askPin = usePin();
  const [direction, setDirection] = useState('in');
  const [cents, setCents] = useState(0);
  const [movedMsg, setMovedMsg] = useState(null);
  const { run, busy, error, setError } = useAction();
  const cash = home.balances.cash_cents ?? 0;
  const savings = home.balances.savings_cents ?? 0;
  const max = direction === 'in' ? cash : savings;
  const key = useMemo(() => newIdempotencyKey(), [direction, cents]); // eslint-disable-line react-hooks/exhaustive-deps
  const accrued = home.balances.interest_accrued_this_month ?? 0;
  const overMax = cents > max;
  const ready = cents > 0 && !overMax;

  function execute() {
    if (!ready) return;
    return run(async () => {
      setMovedMsg(null);
      const base = { family_id: familyId, amount_cents: cents, idempotency_key: key };
      if (direction === 'in') await rpc('move_to_savings', base);
      else {
        const r = await askPin((pin) => rpc('move_from_savings', { ...base, pin }),
          { subtitle: `Move ${formatMoney(cents)} to Cash` });
        if (!r) return;
      }
      setMovedMsg(direction === 'in' ? `Saved ${formatMoney(cents)}!` : `Moved ${formatMoney(cents)} to Cash!`);
      setCents(0);
      refresh();
    });
  }

  function submit(e) {
    e.preventDefault();
    execute();
  }

  const label = !ready
    ? (overMax ? 'Amount too high' : 'Enter an amount')
    : direction === 'in'
      ? `Slide to save ${formatMoney(cents)}`
      : `Slide to move ${formatMoney(cents)}`;

  return (
    <Modal open onClose={onClose} title="Savings">
      <div className="flex flex-col gap-5">
        <div className="relative isolate overflow-hidden rounded-tile bg-surface-2 p-5">
          <BalanceGlow value={savings} ember={false} />
          <p className="section-label">In savings</p>
          <p className="display mt-1 text-[44px]">
            <AnimatedMoney cents={savings} />
          </p>
          <p className="mt-1 text-[14px] text-muted">
            Earns {formatRate(home.family.savings_rate_bps)} a year, paid monthly.
            {accrued > 0 && <> About {formatMoney(Math.floor(accrued))} earned so far this month.</>}
          </p>
        </div>
        <form onSubmit={submit} className="flex flex-col gap-4">
          <Segmented label="Direction" value={direction} onChange={(v) => { setDirection(v); setError(null); setMovedMsg(null); }}
            options={[['in', 'Cash → Savings'], ['out', 'Savings → Cash']]} />
          <CentsDisplayInput
            cents={cents}
            onChange={(v) => { setCents(v); setMovedMsg(null); }}
            overLimit={overMax}
            hint={`Available: ${formatMoney(max)}`}
            presets={[500, 1000, 2500].filter((p) => p <= max || max === 0)}
          />
          {max > 0 && (
            <button type="button" className="-mt-1 self-center text-[14px] font-semibold text-accent-text transition hover:underline active:scale-95"
              onClick={() => { setCents(max); setMovedMsg(null); }}>
              Move all ({formatMoney(max)})
            </button>
          )}
          {movedMsg && <p className="motion-spring-pop text-center text-[15px] font-semibold text-gain">{movedMsg}</p>}
          <ErrorText error={error} />
          <SlideToPay
            label={label}
            busyLabel="Moving…"
            busy={busy}
            disabled={!ready}
            onConfirm={execute}
          />
        </form>
      </div>
    </Modal>
  );
}
