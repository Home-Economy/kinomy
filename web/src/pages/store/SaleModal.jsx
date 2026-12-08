import { useMemo, useState } from 'react';
import { Button, ErrorText, Modal } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { shortDateTime } from '../../lib/dates.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { methodLabel, statusLabel } from './saleText.js';
import LineArt from './LineArt.jsx';

/** One sale for a parent: what was bought, by whom, how; hand it over or refund it. */
export default function SaleModal({ sale: initial, onClose, onChanged }) {
  const { familyId, refresh } = useFamily();
  const askPin = usePin();
  const [sale, setSale] = useState(initial);
  const { run, busy, error } = useAction();
  const refundKey = useMemo(() => newIdempotencyKey(), []);
  const paid = ['to_hand_over', 'handed_over'].includes(sale.status);

  const done = (r) => {
    if (!r) return;
    setSale(r.sale);
    onChanged?.();
    refresh();
  };
  const handOver = () => run(async () => done(await rpc('mark_handed_over', { family_id: familyId, sale_id: sale.sale_id })));
  const refund = () => run(async () => done(await askPin(
    (pin) => rpc('refund_sale', { family_id: familyId, sale_id: sale.sale_id, pin, idempotency_key: refundKey }),
    { subtitle: `Refund ${formatMoney(sale.total_cents)} to ${sale.kid.display_name}` })));

  return (
    <Modal open onClose={onClose} title={sale.kid.display_name}>
      <div className="flex flex-col gap-5">
        <div>
          <p className="display text-[44px] tabular-nums">{formatMoney(sale.total_cents)}</p>
          <p className="text-[15px] text-muted">{statusLabel(sale)} · {methodLabel(sale)}</p>
        </div>
        <ul className="divide-y divide-divider rounded-tile bg-surface-2 px-4">
          {sale.lines.map((l, i) => (
            <li key={i} className="flex items-center gap-3 py-3">
              <span className="grid w-7 place-items-center"><LineArt icon={l.icon} emoji={l.emoji} /></span>
              <span className="min-w-0 flex-1 truncate text-[16px] font-medium">{l.name}{l.quantity > 1 ? ` ×${l.quantity}` : ''}</span>
              <span className="text-[16px] tabular-nums">{formatMoney(l.unit_price_cents * l.quantity)}</span>
            </li>
          ))}
        </ul>
        <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-[14px]">
          {sale.paid_at && <><dt className="text-muted">Paid</dt><dd>{shortDateTime(sale.paid_at)}</dd></>}
          {sale.handed_over_at && <><dt className="text-muted">Handed over</dt><dd>{shortDateTime(sale.handed_over_at)}</dd></>}
          {sale.refunded_at && <><dt className="text-muted">Refunded</dt><dd>{shortDateTime(sale.refunded_at)}</dd></>}
        </dl>
        <ErrorText error={error} />
        {sale.status === 'to_hand_over' && <Button busy={busy} onClick={handOver}>Handed over</Button>}
        {paid && <Button variant="danger" busy={busy} onClick={refund}>Refund {formatMoney(sale.total_cents)}</Button>}
      </div>
    </Modal>
  );
}
