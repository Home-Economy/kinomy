// Picks how the price series is drawn: candles, hollow candles, Heikin Ashi,
// OHLC bars, line or area.
import { useEffect, useRef, useState } from 'react';
import { AreaChart, CandlestickChart, Check, ChevronDown, LineChart } from 'lucide-react';
import { CHART_TYPES } from './chartTypes.js';

const ICONS = { line: LineChart, area: AreaChart };

export default function ChartTypeMenu({ value, onChange }) {
  const [open, setOpen] = useState(false);
  const ref = useRef(null);
  useEffect(() => {
    if (!open) return undefined;
    const close = (e) => { if (!ref.current?.contains(e.target)) setOpen(false); };
    const esc = (e) => { if (e.key === 'Escape') setOpen(false); };
    document.addEventListener('pointerdown', close);
    document.addEventListener('keydown', esc);
    return () => { document.removeEventListener('pointerdown', close); document.removeEventListener('keydown', esc); };
  }, [open]);
  const Icon = ICONS[value] ?? CandlestickChart;
  const label = CHART_TYPES.find(([id]) => id === value)?.[1] ?? 'Candles';
  return (
    <div ref={ref} className="relative">
      <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-haspopup="menu" aria-label={`Chart style: ${label}`} title={label}
        className="flex h-8 items-center gap-1 rounded-lg px-2 text-[13px] font-semibold text-muted hover:bg-surface-2 hover:text-ink">
        <Icon className="size-4" /> <ChevronDown className="size-3.5" />
      </button>
      {open && (
        <ul role="menu" className="absolute left-0 top-9 z-20 w-48 rounded-field border border-divider bg-surface p-1 shadow-xl">
          {CHART_TYPES.map(([id, text]) => {
            const ItemIcon = ICONS[id] ?? CandlestickChart;
            return (
              <li key={id}>
                <button type="button" role="menuitemradio" aria-checked={value === id} onClick={() => { onChange(id); setOpen(false); }}
                  className="flex w-full items-center gap-2 rounded-lg px-3 py-2 text-left text-[14px] hover:bg-surface-2">
                  <ItemIcon className="size-4 text-muted" /> <span className="flex-1">{text}</span>
                  {value === id && <Check className="size-4 text-accent-text" />}
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
