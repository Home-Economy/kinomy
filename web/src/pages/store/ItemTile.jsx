import { formatMoney } from '../../lib/money.js';
import ItemArt from './ItemArt.jsx';

/** One item in a grid: picture, name, price, and how many are left. */
export default function ItemTile({ familyId, item, onClick, badge }) {
  const soldOut = item.stock === 0;
  return (
    <button
      type="button"
      onClick={onClick}
      disabled={soldOut}
      className="group relative flex w-full min-w-0 flex-col overflow-hidden rounded-tile border border-line bg-surface text-left transition hover:border-line-strong active:scale-[0.99] disabled:cursor-default disabled:opacity-45 disabled:active:scale-100"
    >
      <ItemArt
        familyId={familyId}
        item={item}
        emojiClass="text-[46px]"
        className="aspect-[4/3] w-full border-b border-divider bg-bg/55 transition-colors group-hover:bg-surface-2/70"
      />
      <span className="flex w-full min-w-0 flex-col gap-1 p-3.5">
        <span className="truncate text-[14px] font-semibold text-ink">{item.name}</span>
        <span className="flex items-baseline justify-between gap-2">
          <span className="text-[15px] font-semibold tabular-nums text-ink">{formatMoney(item.price_cents)}</span>
          {item.stock != null && (
            <span className={`text-[12px] font-medium ${soldOut ? 'text-loss' : 'text-muted'}`}>
              {soldOut ? 'Sold out' : `${item.stock} left`}
            </span>
          )}
        </span>
      </span>
      {badge > 0 && (
        <span className="animate-pop absolute top-2.5 right-2.5 grid h-6 min-w-6 place-items-center rounded-full bg-accent px-1.5 text-[12px] font-bold text-white shadow-sm">
          {badge}
        </span>
      )}
    </button>
  );
}
