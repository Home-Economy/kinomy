// A dropdown of indicators to toggle on the chart.
import { useEffect, useRef, useState } from 'react';
import { Check, ChartLine } from 'lucide-react';
import { INDICATORS } from './indicators.js';

export default function IndicatorMenu({ value, onChange }) {
  const [open, setOpen] = useState(false);
  const ref = useRef(null);
  useEffect(() => {
    if (!open) return undefined;
    const close = (e) => { if (!ref.current?.contains(e.target)) setOpen(false); };
    document.addEventListener('pointerdown', close);
    return () => document.removeEventListener('pointerdown', close);
  }, [open]);
  const toggle = (id) => onChange(value.includes(id) ? value.filter((v) => v !== id) : [...value, id]);
  return (
    <div ref={ref} className="relative">
      <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open}
        className="flex h-8 items-center gap-1.5 rounded-lg px-2.5 text-[13px] font-semibold text-muted hover:bg-surface-2 hover:text-ink">
        <ChartLine className="size-4" /> Indicators{value.length ? ` (${value.length})` : ''}
      </button>
      {open && (
        <ul className="absolute left-0 top-9 z-20 w-48 rounded-field border border-divider bg-surface p-1 shadow-xl">
          {INDICATORS.map((i) => (
            <li key={i.id}>
              <button type="button" onClick={() => toggle(i.id)}
                className="flex w-full items-center justify-between rounded-lg px-3 py-2 text-left text-[14px] hover:bg-surface-2">
                {i.label}
                {value.includes(i.id) && <Check className="size-4 text-accent-text" />}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
