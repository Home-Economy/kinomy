// The Simple / Advanced pill on the Invest page.
import { Gauge, Sparkles } from 'lucide-react';
import { setInvestMode } from './mode.js';

const MODES = [['simple', 'Simple', Sparkles], ['advanced', 'Advanced', Gauge]];

export default function ModeSwitch({ mode, className = '' }) {
  return (
    <div role="radiogroup" aria-label="Investing mode" className={`inline-flex rounded-full bg-bg p-1 ring-1 ring-inset ring-edge ${className}`}>
      {MODES.map(([id, label, Icon]) => (
        <button key={id} type="button" role="radio" aria-checked={mode === id} onClick={() => setInvestMode(id)}
          className={`inline-flex h-8 items-center gap-1.5 rounded-full px-3.5 text-[13px] font-semibold transition ${mode === id ? 'bg-surface-3 text-ink shadow-sm shadow-black/40' : 'text-muted hover:text-ink'}`}>
          <Icon className="size-3.5" aria-hidden="true" /> {label}
        </button>
      ))}
    </div>
  );
}
