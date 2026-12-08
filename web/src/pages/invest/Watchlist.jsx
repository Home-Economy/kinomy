// The kid's watchlist with live prices: click to chart, drag to reorder,
// add from search, remove with ×. Saved with set_watchlist.
import { memo, useState } from 'react';
import { GripVertical, X } from 'lucide-react';
import RollingNumber from '../../components/RollingNumber.jsx';
import { rpc } from '../../lib/api.js';
import { changePct, formatPct, formatPrice, tone, usePrice } from '../../lib/market.js';
import { ErrorText } from '../../components/ui.jsx';
import SymbolSearch from './SymbolSearch.jsx';

export default function Watchlist({ familyId, items, onChange, selected, onSelect }) {
  const [dragging, setDragging] = useState(null);
  const [dragOver, setDragOver] = useState(null);
  const [error, setError] = useState(null);

  const save = async (symbols, prevItems) => {
    setError(null);
    try {
      const r = await rpc('set_watchlist', { family_id: familyId, symbols });
      onChange(r.items);
    } catch (err) {
      if (prevItems) onChange(prevItems);
      setError(err);
    }
  };
  const add = (symbol, row) => {
    onSelect(symbol);
    if (items.some((i) => i.symbol === symbol)) return;
    const prev = items;
    onChange([...items, row]);
    save([...items.map((i) => i.symbol), symbol], prev);
  };
  const remove = (symbol) => {
    const prev = items;
    const next = items.filter((i) => i.symbol !== symbol);
    onChange(next);
    save(next.map((i) => i.symbol), prev);
  };
  const drop = (target) => {
    setDragOver(null);
    if (dragging == null || dragging === target) return;
    const prev = items;
    const next = items.slice();
    const [moved] = next.splice(dragging, 1);
    next.splice(target, 0, moved);
    setDragging(null);
    onChange(next);
    save(next.map((i) => i.symbol), prev);
  };

  return (
    <div className="flex min-h-0 flex-col gap-2">
      <SymbolSearch familyId={familyId} onPick={add} placeholder="Add a symbol" />
      <ErrorText error={error} />
      {items.length === 0 && <p className="px-2 py-4 text-[14px] text-muted">Search to add stocks and coins to watch.</p>}
      <ul className="min-h-0 flex-1 overflow-y-auto">
        {items.map((it, i) => (
          <WatchlistRow
            key={it.symbol}
            familyId={familyId}
            item={it}
            index={i}
            selected={selected === it.symbol}
            isDragging={dragging === i}
            isDragOver={dragOver === i && dragging !== i}
            onSelect={onSelect}
            onRemove={remove}
            onDragStart={setDragging}
            onDragEnd={() => { setDragging(null); setDragOver(null); }}
            onDragOver={setDragOver}
            onDrop={drop}
          />
        ))}
      </ul>
    </div>
  );
}

const WatchlistRow = memo(function WatchlistRow({
  familyId, item, index, selected, isDragging, isDragOver,
  onSelect, onRemove, onDragStart, onDragEnd, onDragOver, onDrop,
}) {
  const q = usePrice(familyId, item.symbol);
  const price = q?.price ?? item.price;
  const pct = changePct(price, q?.prevClose ?? item.prev_close);
  return (
    <li draggable
      onDragStart={() => onDragStart(index)}
      onDragEnd={onDragEnd}
      onDragOver={(e) => { e.preventDefault(); onDragOver(index); }}
      onDrop={() => onDrop(index)}
      className={`group flex items-center gap-1 rounded-lg pr-1 transition ${selected ? 'bg-surface-2' : 'hover:bg-surface-2/60'} ${isDragging ? 'opacity-50' : ''} ${isDragOver ? 'ring-1 ring-accent-text' : ''}`}>
      <GripVertical className="size-4 shrink-0 cursor-grab text-muted/50" aria-hidden="true" />
      <button type="button" onClick={() => onSelect(item.symbol)} className="flex min-w-0 flex-1 items-center gap-1.5 py-2 text-left">
        <span className="min-w-0 flex-1">
          <span className="block truncate text-[13px] font-semibold">{item.symbol}</span>
          <span className="block truncate text-[12px] text-muted">{item.name}</span>
        </span>
        <span className="shrink-0 text-right text-[13px] tabular-nums">
          <RollingNumber value={Number(price)} format={formatPrice} pulse />
          <span className={`block text-[11px] ${tone(pct)}`}>{formatPct(pct)}</span>
        </span>
      </button>
      <button type="button" aria-label={`Remove ${item.symbol}`} onClick={() => onRemove(item.symbol)}
        className="grid size-6 place-items-center rounded text-muted opacity-100 hover:text-ink focus:opacity-100 [@media(hover:hover)]:opacity-0 [@media(hover:hover)]:group-hover:opacity-100">
        <X className="size-3.5" />
      </button>
    </li>
  );
});
