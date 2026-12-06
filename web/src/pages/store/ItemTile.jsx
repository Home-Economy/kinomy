import { formatMoney } from '../../lib/money.js';
import ItemArt from './ItemArt.jsx';

/** One item in a grid: picture, name, price, and how many are left. */
export default function ItemTile({ familyId, item, onClick, badge }) {
  const soldOut = item.stock === 0;
  return (
    <button type="button" onClick={onClick} disabled={soldOut}
      className="group relative flex w-full min-w-0 flex-col overflow-hidden rounded-lg border border-line bg-surface text-left transition-[border-color,transform] duration-150 hover:border-line-strong active:scale-[0.98] disabled:cursor-default disabled:opacity-50 disabled:active:scale-100">
      <ItemArt familyId={familyId} item={item} className="aspect-[4/3] w-full bg-surface-2" />
      <span className="flex min-w-0 flex-col gap-1 p-3">
        <span className="line-clamp-2 min-h-[2lh] text-[14px] leading-snug font-semibold">{item.name}</span>
        <span className="flex items-baseline justify-between gap-2">
          <span className="money text-[15px] font-semibold">{formatMoney(item.price_cents)}</span>
          {item.stock != null && (
            <span className={`text-[12px] font-medium ${soldOut ? 'text-loss' : 'text-muted'}`}>
              {soldOut ? 'Sold out' : `${item.stock} left`}
            </span>
          )}
        </span>
      </span>
      {badge > 0 && (
        <span className="money animate-pop absolute top-2 right-2 grid h-7 min-w-7 place-items-center rounded-sm bg-accent px-2 text-[14px] font-bold text-on-accent">
          {badge}
        </span>
      )}
    </button>
  );
}
