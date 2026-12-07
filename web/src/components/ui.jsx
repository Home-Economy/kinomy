import { useEffect, useRef, useState } from 'react';
import { Loader2, X } from 'lucide-react';
import { errorMessage } from '../lib/errors.js';
import { formatMoney, parseCents } from '../lib/money.js';

const BUTTON = {
  primary: 'bg-accent text-white hover:bg-accent-hover disabled:bg-surface-2 disabled:text-muted',
  secondary: 'bg-surface-2 text-ink ring-1 ring-inset ring-edge hover:bg-surface-3 disabled:text-muted',
  danger: 'bg-loss/15 text-loss hover:bg-loss/25 disabled:text-muted',
  ghost: 'text-accent-text hover:bg-surface-2',
};

export const pillClass = (variant = 'primary', className = '') =>
  `inline-flex h-12 items-center justify-center gap-2 rounded-full px-6 text-[16px] font-semibold transition active:scale-[0.98] ${BUTTON[variant]} ${className}`;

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
      className={`grid size-10 place-items-center rounded-full bg-surface-2 text-ink transition hover:bg-surface-3 ${className}`}>
      {children}
    </button>
  );
}

export function Card({ className = '', children, ...rest }) {
  return <section {...rest} className={`rounded-card bg-surface p-5 ring-1 ring-inset ring-edge ${className}`}>{children}</section>;
}

/** A hero amount: dollars at full size, cents stepped down (see .money-fraction). */
export function Money({ cents, className = '' }) {
  const text = formatMoney(cents);
  const dot = text.lastIndexOf('.');
  return (
    <span className={`tabular-nums ${className}`} aria-label={text}>
      <span aria-hidden="true">{text.slice(0, dot)}<span className="money-fraction">{text.slice(dot)}</span></span>
    </span>
  );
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

export function Avatar({ name = '?', size = 40, className = '' }) {
  const initial = name.trim().charAt(0).toUpperCase() || '?';
  // A stable hue per name, kept in cool blues/violets so it fits Cobalt.
  let h = 0;
  for (const c of name) h = (h * 31 + c.charCodeAt(0)) % 360;
  const hue = 200 + (h % 80);
  return (
    <span aria-hidden className={`grid shrink-0 place-items-center rounded-full font-semibold text-white ${className}`}
      style={{ width: size, height: size, fontSize: size * 0.42, background: `hsl(${hue} 70% 45%)` }}>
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

const MAX_CENTS = 999_999_999;

/** Dollar amount field with cents-shifting entry (type 5 -> 0.05 -> 0.52 -> 5.25). */
export function AmountInput({ label = 'Amount', value, onChange, autoFocus, hint }) {
  const cents = parseCents(value) ?? 0;
  const formatted = cents === 0 ? '' : (cents / 100).toFixed(2);

  function setCents(next) {
    const clamped = Math.min(Math.max(0, next), MAX_CENTS);
    onChange(clamped === 0 ? '' : (clamped / 100).toFixed(2));
  }

  function handleChange(e) {
    const digits = e.target.value.replace(/\D/g, '');
    if (!digits) return onChange('');
    setCents(Number(digits));
  }

  function handlePaste(e) {
    e.preventDefault();
    const parsed = parseCents(e.clipboardData.getData('text'));
    if (parsed != null) setCents(parsed);
  }

  return (
    <Field label={label} hint={hint}>
      <div className="field flex items-center gap-1 focus-within:ring-2">
        <span className={cents > 0 ? 'text-ink' : 'text-muted'}>$</span>
        <input inputMode="numeric" autoFocus={autoFocus} value={formatted} placeholder="0.00"
          onChange={handleChange} onPaste={handlePaste}
          className="w-full bg-transparent outline-none tabular-nums placeholder:text-muted/70" />
      </div>
    </Field>
  );
}

export function Segmented({ value, onChange, options, label }) {
  return (
    <div role="radiogroup" aria-label={label} className="grid auto-cols-fr grid-flow-col rounded-full bg-bg p-1 ring-1 ring-inset ring-edge">
      {options.map(([v, text]) => (
        <button key={v} type="button" role="radio" aria-checked={value === v} onClick={() => onChange(v)}
          className={`h-9 rounded-full text-[14px] font-semibold transition ${value === v ? 'bg-surface-3 text-ink shadow-sm shadow-black/40' : 'text-muted hover:text-ink'}`}>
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
      className={`kinomy-dialog m-0 mt-auto w-full max-w-none rounded-t-card bg-surface p-0 text-ink sm:m-auto ${wide ? 'sm:max-w-xl' : 'sm:max-w-md'} sm:rounded-card`}>
      {open && (
        <div className="flex max-h-[90dvh] flex-col">
          <header className="flex items-center justify-between gap-4 px-6 pt-5 pb-2">
            <h2 className="display text-[24px]">{title}</h2>
            {onClose && <IconButton label="Close" onClick={onClose}><X className="size-5" /></IconButton>}
          </header>
          <div className="overflow-y-auto px-6 pt-2 pb-6">{children}</div>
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
