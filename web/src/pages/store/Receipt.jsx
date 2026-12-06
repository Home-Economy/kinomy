import { Check } from 'lucide-react';
import { formatMoney } from '../../lib/money.js';

/** The big ✓ after a purchase. */
export default function Receipt({ sale, title = 'Paid', note, children }) {
  return (
    <div className="animate-pop flex flex-col items-center gap-3 py-4 text-center">
      <span className="grid size-20 place-items-center rounded-full bg-gain/15 text-gain"><Check className="size-10" strokeWidth={3} /></span>
      <p className="section-label">{title}</p>
      <p className="display text-[48px] tabular-nums">{formatMoney(sale.total_cents)}</p>
      <p className="text-[16px] font-semibold">{sale.memo}</p>
      {note && <p className="max-w-xs text-[15px] text-muted">{note}</p>}
      {children}
    </div>
  );
}
