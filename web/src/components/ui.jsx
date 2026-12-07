import { useEffect, useRef, useState } from 'react';
import { Loader2, X } from 'lucide-react';
import { errorMessage } from '../lib/errors.js';
import { sanitizeAmount } from '../lib/money.js';

const BUTTON = {
  primary: 'bg-accent text-white hover:bg-accent-hover disabled:bg-surface-2 disabled:text-muted',
  secondary: 'border border-line bg-surface-2 text-ink hover:border-line-strong hover:bg-surface-3 disabled:text-muted',
  danger: 'border border-loss/25 bg-loss/12 text-loss hover:bg-loss/20 disabled:text-muted',
  ghost: 'text-accent-text hover:bg-surface-2',
};

export const pillClass = (variant = 'primary', className = '') =>
  `inline-flex min-h-[44px] items-center justify-center gap-2 rounded-field px-4 py-2 text-[15px] font-semibold transition active:scale-[0.99] ${BUTTON[variant]} ${className}`;

/** A pill button. If onClick returns a promise, it shows a spinner until it settles. */
export function Button({ variant = 'primary', className = '', onClick, busy: busyProp, disabled, children, ...rest }) {
  const [busy, setBusy] = useState(false);
  const isBusy = busy || busyProp;
  async function handle(e) {
    if (!onClick) return;
    const r = onClick(e);
    if (r && typeof r.then === 'function') {
      setBusy(true);
      try { await r; } finally { setBusy(false); }
    }
  }
  return (
    <button
      type="button"
      {...rest}
      onClick={handle}
      disabled={disabled || isBusy}
      className={pillClass(variant, className)}
    >
      {isBusy ? <Loader2 className="size-5 animate-spin" aria-label="Working" /> : children}
    </button>
  );
}

export function IconButton({ label, className = '', children, ...rest }) {
  return (
    <button type="button" aria-label={label} title={label} {...rest}
      className={`grid size-9 place-items-center rounded-field border border-line bg-surface-2 text-ink transition hover:border-line-strong hover:bg-surface-3 ${className}`}>
      {children}
    </button>
  );
}

export function Card({ className = '', children, ...rest }) {
  return <section {...rest} className={`rounded-card border border-line bg-surface p-5 ${className}`}>{children}</section>;
}

export function Spinner({ className = '' }) {
  return <Loader2 className={`size-6 animate-spin text-muted ${className}`} aria-label="Loading" />;
}

export function FullScreenSpinner() {
  return <div className="grid min-h-dvh place-items-center"><Spinner /></div>;
}

export function ErrorText({ error, className = '' }) {
  const msg = errorMessage(error);
  if (!msg) return null;
  return <p role="alert" className={`text-[15px] font-medium text-loss ${className}`}>{msg}</p>;
}

const AVATAR_SWATCHES = ['#2c52c9', '#b8652a', '#246b52', '#475569', '#2b6b84', '#7a5230'];

export function Avatar({ name = '?', size = 40, className = '' }) {
  const initial = name.trim().charAt(0).toUpperCase() || '?';
  let h = 0;
  for (const c of name) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  const bg = AVATAR_SWATCHES[h % AVATAR_SWATCHES.length];
  return (
    <span aria-hidden className={`grid shrink-0 place-items-center rounded-full font-semibold text-white ${className}`}
      style={{ width: size, height: size, fontSize: Math.round(size * 0.42), background: bg }}>
      {initial}
    </span>
  );
}

// Bo the bull. Brand moments only, never on money-critical screens.
// Art lives in /bo/<pose>.webp (built by scripts/bo-assets.mjs). Every pose is
// square except "peeking", Bo's head, which is wider than tall; size is its width.
export function Mascot({ pose = 'waving', size = 120, alt = '', className = '' }) {
  const height = pose === 'peeking' ? Math.round((size * 345) / 512) : size;
  return <img src={`/bo/${pose}.webp`} width={size} height={height} alt={alt} draggable={false} className={`select-none ${className}`} />;
}

export function Field({ label, hint, children }) {
  return (
    <label className="flex flex-col gap-2">
      <span className="section-label">{label}</span>
      {children}
      {hint && <span className="text-[13px] text-muted">{hint}</span>}
    </label>
  );
}

export function TextInput({ label, hint, ...rest }) {
  return <Field label={label} hint={hint}><input className="field" {...rest} /></Field>;
}

/** Dollar amount field; value is the text, parse with parseCents. */
export function AmountInput({ label = 'Amount', value, onChange, autoFocus, hint }) {
  return (
    <Field label={label} hint={hint}>
      <div className="field flex items-center gap-1 focus-within:ring-2">
        <span className="text-muted">$</span>
        <input inputMode="decimal" autoFocus={autoFocus} value={value} placeholder="0.00"
          onChange={(e) => onChange(sanitizeAmount(e.target.value))}
          className="w-full bg-transparent outline-none tabular-nums placeholder:text-muted/70" />
      </div>
    </Field>
  );
}

export function Segmented({ value, onChange, options, label }) {
  return (
    <div role="radiogroup" aria-label={label} className="grid auto-cols-fr grid-flow-col gap-1 rounded-field border border-line bg-bg p-1">
      {options.map(([v, text]) => (
        <button key={v} type="button" role="radio" aria-checked={value === v} onClick={() => onChange(v)}
          className={`min-h-8 rounded-[7px] px-2.5 py-1 text-[13px] font-semibold transition ${value === v ? 'bg-surface-2 text-ink shadow-xs ring-1 ring-line-strong' : 'text-muted hover:text-ink'}`}>
          {text}
        </button>
      ))}
    </div>
  );
}

export function Toggle({ checked, onChange, label, disabled }) {
  return (
    <label className="flex items-center justify-between gap-4 py-1">
      <span className="text-[16px] font-medium">{label}</span>
      <button type="button" role="switch" aria-checked={checked} aria-label={label} disabled={disabled}
        onClick={() => onChange(!checked)}
        className={`relative h-7 w-12 rounded-full transition ${checked ? 'bg-accent' : 'bg-surface-2'} disabled:opacity-50`}>
        <span className={`absolute top-0.5 size-6 rounded-full bg-white shadow transition-all ${checked ? 'left-[22px]' : 'left-0.5'}`} />
      </button>
    </label>
  );
}

/** A centered dialog on desktop, a bottom sheet on phones. */
export function Modal({ open, onClose, title, children, wide = false }) {
  const ref = useRef(null);
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) d.showModal();
    if (!open && d.open) d.close();
  }, [open]);
  return (
    <dialog ref={ref} onCancel={(e) => { e.preventDefault(); onClose?.(); }}
      onClick={(e) => { if (e.target === ref.current) onClose?.(); }}
      className={`m-0 mt-auto w-full max-w-none rounded-t-card border border-line bg-surface p-0 text-ink shadow-2xl shadow-black/60 backdrop:bg-black/65 backdrop:backdrop-blur-[2px] sm:m-auto ${wide ? 'sm:max-w-xl' : 'sm:max-w-md'} sm:rounded-card`}>
      {open && (
        <div className="animate-pop flex max-h-[90dvh] flex-col">
          <header className="flex items-center justify-between gap-4 border-b border-divider px-6 py-4">
            <h2 className="display text-[22px]">{title}</h2>
            {onClose && <IconButton label="Close" onClick={onClose}><X className="size-4" /></IconButton>}
          </header>
          <div className="overflow-y-auto px-6 py-5">{children}</div>
        </div>
      )}
    </dialog>
  );
}

export function EmptyState({ title, body, pose = 'sleeping', children }) {
  return (
    <div className="flex flex-col items-center gap-3 px-6 py-10 text-center">
      <Mascot pose={pose} size={96} />
      <p className="text-[17px] font-semibold">{title}</p>
      {body && <p className="max-w-sm text-[15px] text-muted">{body}</p>}
      {children}
    </div>
  );
}
