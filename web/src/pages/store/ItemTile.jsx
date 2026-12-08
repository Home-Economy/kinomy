import { formatMoney } from '../../lib/money.js';
import ItemArt from './ItemArt.jsx';

/** One item in a grid: picture, name, price, and how many are left. */
export default function ItemTile({ familyId, item, onClick, badge }) {
  const soldOut = item.stock === 0;
  return (
    <button type="button" onClick={onClick} disabled={soldOut}
      className="group relative flex w-full min-w-0 flex-col overflow-hidden rounded-tile bg-surface ring-1 ring-inset ring-edge text-left transition hover:bg-surface-2 active:scale-[0.98] disabled:cursor-default disabled:opacity-45 disabled:active:scale-100">
      <ItemArt familyId={familyId} item={item} className="aspect-square w-full group-hover:bg-surface-3" />
      <span className="flex flex-col gap-0.5 p-3">
        <span className="truncate text-[15px] font-semibold">{item.name}</span>
        <span className="flex items-baseline justify-between gap-2">
          <span className="text-[15px] font-semibold tabular-nums text-accent-text">{formatMoney(item.price_cents)}</span>
          {item.stock != null && (
            <span className={`text-[12px] font-medium ${soldOut ? 'text-loss' : 'text-muted'}`}>
              {soldOut ? 'Sold out' : `${item.stock} left`}
            </span>
          )}
        </span>
      </span>
      {badge > 0 && (
        <span className="animate-pop absolute top-2 right-2 grid h-7 min-w-7 place-items-center rounded-full bg-accent px-2 text-[14px] font-bold text-white shadow-lg">
          {badge}
        </span>
      )}
    </button>
  );
}
