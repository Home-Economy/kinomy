import { ShoppingBag } from 'lucide-react';
import { Avatar, Button, Glyph, Money, Section } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { errorMessage } from '../../lib/errors.js';
import { formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { useState } from 'react';

/** Money requests waiting on me (pay with PIN, or decline), and mine waiting on others. */
export default function RequestsSection() {
  const { home, familyId, refresh } = useFamily();
  const askPin = usePin();
  const [error, setError] = useState(null);
  const incoming = home.requests_incoming ?? [];
  const outgoing = home.requests_outgoing ?? [];
  const store = home.store_requests ?? [];
  if (!incoming.length && !outgoing.length && !store.length) return null;

  const act = (fn) => async () => {
    setError(null);
    try { await fn(); refresh(); } catch (err) { setError(err); }
  };

  return (
    <Section title="Requests" count={incoming.length + store.length + outgoing.length} boxed>
      {error && <p role="alert" className="px-5 text-[14px] font-medium text-loss">{errorMessage(error)}</p>}
      <ul className="divide-y divide-line px-5">
        {store.map((s) => (
          <li key={s.sale_id} className="grid grid-cols-[auto_minmax(0,1fr)] items-center gap-x-3 gap-y-2.5 py-3.5 sm:grid-cols-[auto_minmax(0,1fr)_auto]">
            <Glyph icon={ShoppingBag} tone="accent" />
            <div className="min-w-0 flex-1">
              <p className="text-[15px] font-semibold">The store asks for <Money cents={s.total_cents} /></p>
              <p className="truncate text-[13px] text-muted">{s.memo} · {relative(s.created_at)}</p>
            </div>
            <div className="col-span-2 flex gap-2 pl-12 sm:col-span-1 sm:pl-0">
              <Button variant="secondary" size="sm" onClick={act(() =>
                rpc('respond_store_request', { family_id: familyId, sale_id: s.sale_id, accept: false }))}>
                Decline
              </Button>
              <Button size="sm" onClick={act(async () => {
                const key = newIdempotencyKey();
                await askPin((pin) => rpc('respond_store_request', { family_id: familyId, sale_id: s.sale_id, accept: true, pin, idempotency_key: key }),
                  { subtitle: `Pay ${formatMoney(s.total_cents)} at the store` });
              })}>
                Pay
              </Button>
            </div>
          </li>
        ))}
        {incoming.map((r) => (
          <li key={r.request_id} className="grid grid-cols-[auto_minmax(0,1fr)] items-center gap-x-3 gap-y-2.5 py-3.5 sm:grid-cols-[auto_minmax(0,1fr)_auto]">
            <Avatar name={r.from.display_name} size={36} />
            <div className="min-w-0 flex-1">
              <p className="text-[15px] font-semibold">{r.from.display_name} asks for <Money cents={r.amount_cents} /></p>
              <p className="truncate text-[13px] text-muted">{r.memo ? `${r.memo} · ` : ''}{relative(r.created_at)}</p>
            </div>
            <div className="col-span-2 flex gap-2 pl-12 sm:col-span-1 sm:pl-0">
              <Button variant="secondary" size="sm" onClick={act(() =>
                rpc('respond_request', { family_id: familyId, request_id: r.request_id, accept: false, idempotency_key: newIdempotencyKey() }))}>
                Decline
              </Button>
              <Button size="sm" onClick={act(async () => {
                const key = newIdempotencyKey();
                await askPin((pin) => rpc('respond_request', { family_id: familyId, request_id: r.request_id, accept: true, pin, idempotency_key: key }),
                  { subtitle: `Pay ${r.from.display_name} ${formatMoney(r.amount_cents)}` });
              })}>
                Pay
              </Button>
            </div>
          </li>
        ))}
        {outgoing.map((r) => (
          <li key={r.request_id} className="flex items-center gap-3 py-3.5">
            <Avatar name={r.to.display_name} size={36} />
            <div className="min-w-0 flex-1">
              <p className="text-[15px] font-semibold">You asked {r.to.display_name} for <Money cents={r.amount_cents} /></p>
              <p className="truncate text-[13px] text-muted">Waiting · {r.memo ? `${r.memo} · ` : ''}{relative(r.created_at)}</p>
            </div>
            <Button variant="quiet" size="sm" onClick={act(() =>
              rpc('cancel_request', { family_id: familyId, request_id: r.request_id }))}>
              Cancel
            </Button>
          </li>
        ))}
      </ul>
    </Section>
  );
}
