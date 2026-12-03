import { useEffect, useMemo, useState } from 'react';
import { ArrowLeft, Send, ScanLine } from 'lucide-react';
import { Avatar, Button, ErrorText, Spinner } from '../../components/ui.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import Receipt from '../store/Receipt.jsx';
import QrScanner from './QrScanner.jsx';

/**
 * Taking payment for a cart: scan the kid's pay code, or send them a request
 * and wait. `args` are the register_* cart arguments. onPaid clears the cart.
 */
export default function Checkout({ args, onBack, onPaid }) {
  const { familyId, home } = useFamily();
  const [step, setStep] = useState('choose'); // choose | scan | pick | waiting | paid
  const [attempt, setAttempt] = useState(0); // a new idempotency key per scan or request
  const [sale, setSale] = useState(null);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const key = useMemo(() => newIdempotencyKey(), [attempt]); // eslint-disable-line react-hooks/exhaustive-deps
  const kids = home.members.filter((m) => m.role === 'kid');

  const start = (next) => { setError(null); setAttempt((a) => a + 1); setStep(next); };

  async function charge(code) {
    setBusy(true);
    try {
      const r = await rpc('register_charge_code', { family_id: familyId, code, ...args, idempotency_key: key });
      setSale(r.sale);
      setStep('paid');
    } catch (err) {
      setError(err);
      setStep('choose');
    } finally {
      setBusy(false);
    }
  }

  async function request(kid) {
    setBusy(true);
    setError(null);
    try {
      const r = await rpc('register_request', { family_id: familyId, kid_id: kid.membership_id, ...args, idempotency_key: key });
      setSale(r.sale);
      setStep('waiting');
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  async function cancel() {
    try { await rpc('cancel_store_request', { family_id: familyId, sale_id: sale.sale_id }); } catch { /* already resolved */ }
    setSale(null);
    setStep('choose');
  }

  // Paid: show the receipt, then start the next sale.
  useEffect(() => {
    if (step !== 'paid') return undefined;
    const t = setTimeout(onPaid, 5000);
    return () => clearTimeout(t);
  }, [step, onPaid]);

  return (
    <div className="flex flex-col gap-5">
      {step !== 'paid' && (
        <div className="flex items-center gap-3">
          <button type="button" onClick={step === 'choose' ? onBack : step === 'waiting' ? cancel : () => setStep('choose')}
            className="grid size-10 place-items-center rounded-full bg-surface-2 hover:bg-[#2c3449]" aria-label="Back">
            <ArrowLeft className="size-5" />
          </button>
          <p className="display text-[32px] tabular-nums">{formatMoney(args.amount_cents)}</p>
        </div>
      )}

      {step === 'choose' && (
        <div className="flex flex-col gap-3">
          <ErrorText error={error} />
          <Button className="h-16 text-[18px]" onClick={() => start('scan')}><ScanLine className="size-6" /> Scan pay code</Button>
          <Button variant="secondary" className="h-16 text-[18px]" onClick={() => start('pick')}><Send className="size-6" /> Send a request</Button>
          <p className="text-center text-[14px] text-muted">The kid opens Home → Pay at the store to show a code.</p>
        </div>
      )}

      {step === 'scan' && (
        <div className="flex flex-col gap-3">
          {busy ? <div className="grid aspect-square place-items-center rounded-tile bg-surface"><Spinner /></div>
            : <QrScanner onCode={charge} />}
          <p className="text-center text-[15px] text-muted">Hold the kid&rsquo;s code in the frame.</p>
        </div>
      )}

      {step === 'pick' && (
        <div className="flex flex-col gap-2">
          <p className="section-label">Who&rsquo;s paying?</p>
          <ErrorText error={error} />
          {kids.map((k) => (
            <button key={k.membership_id} type="button" disabled={busy} onClick={() => request(k)}
              className="flex items-center gap-3 rounded-tile bg-surface p-3 text-left transition hover:bg-surface-2 disabled:opacity-50">
              <Avatar name={k.display_name} size={44} />
              <span className="flex-1 text-[17px] font-semibold">{k.display_name}</span>
              <span className="text-[14px] text-muted">${k.handle}</span>
            </button>
          ))}
        </div>
      )}

      {step === 'waiting' && sale && (
        <RequestWait sale={sale} onPaid={(s) => { setSale(s); setStep('paid'); }}
          onClosed={(s) => { setSale(null); setError({ code: `request_${s.status}`, detail: `${s.kid.display_name} ${s.status} the request.` }); setStep('choose'); }}
          onCancel={cancel} />
      )}

      {step === 'paid' && sale && (
        <Receipt sale={sale} title={`${sale.kid.display_name} paid`}>
          <Button className="mt-4 w-full" onClick={onPaid}>Next sale</Button>
        </Receipt>
      )}
    </div>
  );
}

/** "Waiting for Kim…" until the kid pays, declines, or the request expires. */
function RequestWait({ sale, onPaid, onClosed, onCancel }) {
  const { familyId, version } = useFamily();
  useEffect(() => {
    let live = true;
    rpc('store_sale', { family_id: familyId, sale_id: sale.sale_id }).then(({ sale: s }) => {
      if (!live || s.status === 'awaiting_payment') return;
      if (s.status === 'handed_over') onPaid(s);
      else onClosed(s);
    }, () => {});
    return () => { live = false; };
  }, [familyId, sale.sale_id, version]); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <div className="flex flex-col items-center gap-4 rounded-tile bg-surface p-8 text-center">
      <Avatar name={sale.kid.display_name} size={72} />
      <p className="text-[20px] font-semibold">Waiting for {sale.kid.display_name}&hellip;</p>
      <p className="text-[15px] text-muted">They&rsquo;ll get &ldquo;Pay {formatMoney(sale.total_cents)}?&rdquo; on their phone.</p>
      <Spinner />
      <Button variant="ghost" onClick={onCancel}>Cancel request</Button>
    </div>
  );
}
