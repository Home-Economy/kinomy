import { useMemo, useState } from 'react';
import { Minus, Plus } from 'lucide-react';
import { Button, ErrorText, IconButton, Modal } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { newIdempotencyKey, rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import ItemArt from './ItemArt.jsx';
import Receipt from './Receipt.jsx';

/** Buy one item from the kid's phone: charged now, a parent hands it over. */
export default function BuyModal({ item, onClose, onBought }) {
  const { familyId, home, refresh } = useFamily();
  const askPin = usePin();
  const [qty, setQty] = useState(1);
  const [sale, setSale] = useState(null);
  const { run, busy, error } = useAction();
  const max = Math.min(10, item.stock ?? 10);
  const total = item.price_cents * qty;
  const cash = home.balances.cash_cents ?? 0;
  // One key per intent: a retry of the same purchase reuses it.
  const key = useMemo(() => newIdempotencyKey(), [item.item_id, item.price_cents, qty]); // eslint-disable-line react-hooks/exhaustive-deps

  const buy = () => run(async () => {
    const r = await askPin((pin) => rpc('buy_item', {
      family_id: familyId, item_id: item.item_id, quantity: qty,
      expected_price_cents: item.price_cents, pin, idempotency_key: key,
    }), { subtitle: `Buy ${item.name}${qty > 1 ? ` ×${qty}` : ''} for ${formatMoney(total)}` });
    if (!r) return;
    setSale(r.sale);
    refresh();
  }).finally(() => onBought?.());

  return (
    <Modal open onClose={onClose} title={sale ? 'Bought!' : item.name}>
      {sale ? (
        <Receipt sale={sale} title="You paid" note="Ask a parent for it. It's on their hand-over list.">
          <Button className="mt-3 w-full" onClick={onClose}>Done</Button>
        </Receipt>
      ) : (
        <div className="flex flex-col gap-5">
          <ItemArt familyId={familyId} item={item} className="aspect-[4/3] w-full rounded-tile" emojiClass="text-[96px]" />
          <div className="flex items-center justify-between">
            <span className="text-[17px] font-semibold tabular-nums">{formatMoney(item.price_cents)} each</span>
            <div className="flex items-center gap-3">
              <IconButton className="disabled:opacity-40" label="One less" disabled={qty <= 1} onClick={() => setQty((q) => q - 1)}><Minus className="size-5" /></IconButton>
              <span className="w-6 text-center text-[20px] font-semibold tabular-nums" aria-live="polite">{qty}</span>
              <IconButton className="disabled:opacity-40" label="One more" disabled={qty >= max} onClick={() => setQty((q) => q + 1)}><Plus className="size-5" /></IconButton>
            </div>
          </div>
          {item.stock != null && <p className="-mt-3 text-[14px] text-muted">{item.stock} left</p>}
          <ErrorText error={error} />
          <Button busy={busy} disabled={total > cash || home.me.frozen} onClick={buy}>
            Buy for {formatMoney(total)}
          </Button>
          {total > cash && <p className="-mt-2 text-center text-[14px] text-muted">You have {formatMoney(cash)}.</p>}
          {home.me.frozen && <p className="-mt-2 text-center text-[14px] text-muted">Your wallet is frozen.</p>}
        </div>
      )}
    </Modal>
  );
}
