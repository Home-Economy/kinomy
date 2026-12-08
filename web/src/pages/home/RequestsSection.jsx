import { ShoppingBag } from 'lucide-react';
import { Avatar, Button, Card } from '../../components/ui.jsx';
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
    <Card className="flex flex-col gap-1">
      <h2 className="section-label">Requests</h2>
      {error && <p role="alert" className="text-[15px] font-medium text-loss">{errorMessage(error)}</p>}
      <ul className="divide-y divide-divider">
        {store.map((s) => (
          <li key={s.sale_id} className="flex flex-wrap items-center gap-3 py-3">
            <span aria-hidden className="grid size-10 shrink-0 place-items-center rounded-full bg-surface-2 text-ink ring-1 ring-inset ring-edge"><ShoppingBag className="size-[18px]" /></span>
            <div className="min-w-[11rem] flex-1">
              <p className="text-[16px] font-semibold">Store asks for <span className="tabular-nums">{formatMoney(s.total_cents)}</span></p>
              <p className="truncate text-[14px] text-muted">{s.memo} · {relative(s.created_at)}</p>
            </div>
            <div className="flex gap-2">
              <Button variant="secondary" className="h-10 px-4 text-[15px]" onClick={act(() =>
                rpc('respond_store_request', { family_id: familyId, sale_id: s.sale_id, accept: false }))}>
                Decline
              </Button>
              <Button className="h-10 px-4 text-[15px]" onClick={act(async () => {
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
          <li key={r.request_id} className="flex flex-wrap items-center gap-3 py-3">
            <Avatar name={r.from.display_name} />
            <div className="min-w-[11rem] flex-1">
              <p className="text-[16px] font-semibold"><span>{r.from.display_name}</span> asks for <span className="tabular-nums">{formatMoney(r.amount_cents)}</span></p>
              <p className="truncate text-[14px] text-muted">{r.memo ? `${r.memo} · ` : ''}{relative(r.created_at)}</p>
            </div>
            <div className="flex gap-2">
              <Button variant="secondary" className="h-10 px-4 text-[15px]" onClick={act(() =>
                rpc('respond_request', { family_id: familyId, request_id: r.request_id, accept: false, idempotency_key: newIdempotencyKey() }))}>
                Decline
              </Button>
              <Button className="h-10 px-4 text-[15px]" onClick={act(async () => {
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
          <li key={r.request_id} className="flex items-center gap-3 py-3">
            <Avatar name={r.to.display_name} />
            <div className="min-w-[11rem] flex-1">
              <p className="text-[16px] font-semibold">You asked {r.to.display_name} for <span className="tabular-nums">{formatMoney(r.amount_cents)}</span></p>
              <p className="truncate text-[14px] text-muted">Waiting · {r.memo ? `${r.memo} · ` : ''}{relative(r.created_at)}</p>
            </div>
            <Button variant="ghost" className="h-10 px-4 text-[15px]" onClick={act(() =>
              rpc('cancel_request', { family_id: familyId, request_id: r.request_id }))}>
              Cancel
            </Button>
          </li>
        ))}
      </ul>
    </Card>
  );
}
