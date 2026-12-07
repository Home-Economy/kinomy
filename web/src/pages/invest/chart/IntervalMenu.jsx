// Candle size for the chart: Auto (follows the range buttons) or a fixed
// interval from 5 seconds to 1 week.
import { useEffect, useRef, useState } from 'react';
import { Check, ChevronDown, Timer } from 'lucide-react';
import { INTERVAL_GROUPS, intervalLabel } from './intervals.js';

export default function IntervalMenu({ value, onChange }) {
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
  const pick = (v) => { onChange(v); setOpen(false); };
  return (
    <div ref={ref} className="relative">
      <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-haspopup="menu" aria-label="Candle interval"
        className={`flex h-8 items-center gap-1 rounded-lg px-2.5 text-[13px] font-semibold hover:bg-surface-2 hover:text-ink ${value ? 'bg-surface-2 text-ink' : 'text-muted'}`}>
        <Timer className="size-4" /> {value ? intervalLabel(value) : 'Auto'} <ChevronDown className="size-3.5" />
      </button>
      {open && (
        <div role="menu" className="absolute left-0 top-9 z-20 w-56 rounded-field border border-divider bg-surface p-2 shadow-xl">
          <button type="button" role="menuitemradio" aria-checked={!value} onClick={() => pick(null)}
            className="flex w-full items-center justify-between rounded-lg px-3 py-2 text-left text-[14px] hover:bg-surface-2">
            Auto <span className="text-[12px] text-muted">from range</span>
            {!value && <Check className="size-4 text-accent-text" />}
          </button>
          {INTERVAL_GROUPS.map(([group, items]) => (
            <div key={group} className="mt-1">
              <p className="px-3 pt-1 pb-1 text-[11px] font-semibold uppercase tracking-wide text-muted">{group}</p>
              <div className="grid grid-cols-3 gap-1">
                {items.map(([id, label]) => (
                  <button key={id} type="button" role="menuitemradio" aria-checked={value === id} onClick={() => pick(id)}
                    className={`h-8 rounded-lg text-[13px] font-semibold ${value === id ? 'bg-accent text-white' : 'hover:bg-surface-2'}`}>
                    {label}
                  </button>
                ))}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
