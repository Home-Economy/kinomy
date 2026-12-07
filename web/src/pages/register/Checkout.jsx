import { useEffect, useRef, useState } from 'react';
import { ArrowLeft, Send, ScanLine } from 'lucide-react';
import { Avatar, Button, ErrorText, Spinner } from '../../components/ui.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import Receipt from '../store/Receipt.jsx';
import QrScanner from './QrScanner.jsx';

/**
 * Taking payment for a cart: scan the kid's pay code, or send them a request
 * and wait. `args` are the register_* cart arguments. onPaid clears the cart;
 * onStale reloads the store after a price or stock change.
 */
export default function Checkout({ args, onBack, onPaid, onStale }) {
  const { familyId, home } = useFamily();
  const [step, setStep] = useState('choose'); // choose | scan | pick | waiting | paid
  const [sale, setSale] = useState(null);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  // One key for this whole checkout: a retry after a lost response (another
  // scan, tap or request) replays the first charge instead of charging twice.
  // A failed attempt rolls back on the server, so the key stays usable.
  const [key] = useState(newIdempotencyKey);
  const pending = useRef(null); // a request still waiting for the kid
  const kids = home.members.filter((m) => m.role === 'kid');

  const start = (next) => { setError(null); setStep(next); };
  const fail = (err) => {
    setError(err);
    if (['price_changed', 'item_not_found', 'out_of_stock'].includes(err?.code)) onStale?.();
  };

  // Leaving checkout (or the register) never leaves a request open behind it.
  useEffect(() => () => {
    if (pending.current) rpc('cancel_store_request', { family_id: familyId, sale_id: pending.current }).catch(() => {});
  }, [familyId]);

  async function charge(code) {
    setBusy(true);
    try {
      const r = await rpc('register_charge_code', { family_id: familyId, code, ...args, idempotency_key: key });
      setSale(r.sale);
      setStep('paid');
    } catch (err) {
      fail(err);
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
      pending.current = r.sale.sale_id;
      setStep('waiting');
    } catch (err) {
      fail(err);
    } finally {
      setBusy(false);
    }
  }

  // Cancel can lose a race with the kid paying: then show what happened.
  async function cancel() {
    const id = sale.sale_id;
    pending.current = null;
    try {
      await rpc('cancel_store_request', { family_id: familyId, sale_id: id });
      setSale(null);
      setStep('choose');
    } catch {
      const { sale: s } = await rpc('store_sale', { family_id: familyId, sale_id: id }).catch(() => ({ sale: null }));
      if (s?.status === 'handed_over') return paidRequest(s);
      setSale(null);
      setStep('choose');
    }
  }

  function paidRequest(s) {
    pending.current = null;
    setSale(s);
    setStep('paid');
  }

  function closedRequest(s) {
    pending.current = null;
    setSale(null);
    setError({ code: `request_${s.status}`, detail: `${s.kid.display_name}'s request was ${s.status}.` });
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
            className="grid size-10 place-items-center rounded-full bg-surface-2 hover:bg-surface-3" aria-label="Back">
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
              className="flex items-center gap-3 rounded-tile bg-surface ring-1 ring-inset ring-edge p-3 text-left transition hover:bg-surface-2 disabled:opacity-50">
              <Avatar name={k.display_name} size={44} />
              <span className="flex-1 text-[17px] font-semibold">{k.display_name}</span>
              <span className="text-[14px] text-muted">${k.handle}</span>
            </button>
          ))}
        </div>
      )}

      {step === 'waiting' && sale && (
        <RequestWait sale={sale} onPaid={paidRequest} onClosed={closedRequest} onCancel={cancel} />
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
  const [tick, setTick] = useState(0);
  // Check again just after it expires (the server marks it expired on read).
  useEffect(() => {
    const ms = new Date(sale.expires_at).getTime() - Date.now() + 1000;
    const t = setTimeout(() => setTick((n) => n + 1), Math.max(ms, 1000));
    return () => clearTimeout(t);
  }, [sale.expires_at]);
  useEffect(() => {
    let live = true;
    rpc('store_sale', { family_id: familyId, sale_id: sale.sale_id }).then(({ sale: s }) => {
      if (!live || s.status === 'awaiting_payment') return;
      if (s.status === 'handed_over') onPaid(s);
      else onClosed(s);
    }, () => {});
    return () => { live = false; };
  }, [familyId, sale.sale_id, version, tick]); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <div className="flex flex-col items-center gap-4 rounded-tile bg-surface ring-1 ring-inset ring-edge p-8 text-center">
      <Avatar name={sale.kid.display_name} size={72} />
      <p className="text-[20px] font-semibold">Waiting for {sale.kid.display_name}&hellip;</p>
      <p className="text-[15px] text-muted">They&rsquo;ll get &ldquo;Pay {formatMoney(sale.total_cents)}?&rdquo; on their phone.</p>
      <Spinner />
      <Button variant="ghost" onClick={onCancel}>Cancel request</Button>
    </div>
  );
}
