// kinomy's interface kit. Every screen builds from these; see docs/design-system.md.
import { useEffect, useId, useRef, useState } from 'react';
import { Loader2, X } from 'lucide-react';
import { errorMessage } from '../lib/errors.js';
import { formatMoney, sanitizeAmount } from '../lib/money.js';

/* ---------- Buttons ---------- */

const BUTTON = {
  primary: 'bg-accent text-on-accent hover:bg-accent-hover disabled:bg-surface-3 disabled:text-muted',
  secondary: 'bg-surface-2 text-ink border border-line hover:bg-surface-3 hover:border-line-strong disabled:text-muted',
  danger: 'bg-loss-soft text-loss hover:bg-loss/20 disabled:text-muted',
  ghost: 'text-accent-text hover:bg-accent-soft disabled:text-muted',
  quiet: 'text-ink-2 hover:bg-surface-2 hover:text-ink disabled:text-muted',
};
const SIZE = {
  sm: 'h-9 px-3.5 text-[14px] gap-1.5 rounded-sm',
  md: 'h-11 px-4.5 text-[15px] gap-2 rounded-md',
  lg: 'h-13 px-4 sm:px-6 text-[16px] gap-2 rounded-md',
};

// eslint-disable-next-line react-refresh/only-export-components
export const buttonClass = (variant = 'primary', size = 'md', className = '') =>
  `inline-flex shrink-0 items-center justify-center font-semibold whitespace-nowrap select-none transition-[background-color,border-color,color,transform] duration-150 active:scale-[0.98] disabled:active:scale-100 ${SIZE[size]} ${BUTTON[variant]} ${className}`;
/** @deprecated use buttonClass */
// eslint-disable-next-line react-refresh/only-export-components
export const pillClass = (variant = 'primary', className = '') => buttonClass(variant, 'lg', className);

/**
 * If onClick returns a promise, the button shows a spinner and ignores
 * further presses until it settles, so a double click can't send twice.
 */
export function Button({ variant = 'primary', size = 'md', className = '', onClick, busy: busyProp, disabled, children, ...rest }) {
  const [busy, setBusy] = useState(false);
  const isBusy = busy || busyProp;
  async function handle(e) {
    if (!onClick || isBusy) return;
    const r = onClick(e);
    if (r && typeof r.then === 'function') {
      setBusy(true);
      try { await r; } finally { setBusy(false); }
    }
  }
  return (
    <button type="button" {...rest} onClick={handle} disabled={disabled || isBusy} aria-busy={isBusy || undefined}
      className={`${buttonClass(variant, size, className)} relative`}>
      <span className={`inline-flex items-center gap-[inherit] ${isBusy ? 'invisible' : ''}`}>{children}</span>
      {isBusy && <Loader2 className="absolute size-5 animate-spin" aria-label="Working" />}
    </button>
  );
}

export function IconButton({ label, className = '', children, ...rest }) {
  return (
    <button type="button" aria-label={label} title={label} {...rest}
      className={`grid size-10 shrink-0 place-items-center rounded-md text-ink-2 transition-colors duration-150 hover:bg-surface-2 hover:text-ink disabled:opacity-40 ${className}`}>
      {children}
    </button>
  );
}

/* ---------- Containers ---------- */

/** A bordered surface. Use only when the grouping needs a boundary. */
export function Card({ className = '', as: Tag = 'section', children, ...rest }) {
  return <Tag {...rest} className={`rounded-lg border border-line bg-surface p-5 ${className}`}>{children}</Tag>;
}

/** A titled group: label on the left, optional action on the right. No box by default. */
export function Section({ title, count, action, className = '', children, boxed = false }) {
  const id = useId();
  const body = (
    <>
      {(title || action) && (
        <header className={`flex min-h-8 items-center justify-between gap-3 ${boxed ? 'px-5 pt-4' : 'mb-1'}`}>
          {title && (
            <h2 id={id} className="section-label">
              {title}{count != null && <span className="ml-1.5 font-medium text-muted/70 money">{count}</span>}
            </h2>
          )}
          {action}
        </header>
      )}
      {children}
    </>
  );
  return boxed
    ? <section aria-labelledby={title ? id : undefined} className={`rounded-lg border border-line bg-surface ${className}`}>{body}</section>
    : <section aria-labelledby={title ? id : undefined} className={className}>{body}</section>;
}

/** A list where rows sit on hairlines instead of inside their own cards. */
export function List({ className = '', children }) {
  return <ul className={`divide-y divide-line ${className}`}>{children}</ul>;
}

/** A standard row: leading visual, two lines of text, trailing content. */
export function Row({ leading, title, subtitle, trailing, className = '', children }) {
  return (
    <li className={`flex items-center gap-3 py-3 ${className}`}>
      {leading}
      <div className="min-w-0 flex-1">
        <div className="truncate text-[15px] font-semibold leading-snug">{title}</div>
        {subtitle && <div className="truncate text-[13px] leading-snug text-muted">{subtitle}</div>}
        {children}
      </div>
      {trailing}
    </li>
  );
}

/* ---------- Feedback ---------- */

export function Spinner({ className = '' }) {
  return <Loader2 className={`size-5 animate-spin text-muted ${className}`} aria-label="Loading" />;
}

export function FullScreenSpinner() {
  return (
    <div className="grid min-h-dvh place-items-center" role="status">
      <div className="flex flex-col items-center gap-4">
        <img src="/bo/peeking.webp" width={72} height={49} alt="" className="opacity-90" />
        <Spinner />
      </div>
    </div>
  );
}

/** Placeholder bars shaped like the content that is loading. */
export function Skeleton({ className = '' }) {
  return <span aria-hidden className={`block skeleton ${className}`} />;
}

export function SkeletonRows({ rows = 4 }) {
  return (
    <ul aria-busy="true" aria-label="Loading" className="divide-y divide-line">
      {Array.from({ length: rows }, (_, i) => (
        <li key={i} className="flex items-center gap-3 py-3.5">
          <Skeleton className="size-9 rounded-full" />
          <span className="flex flex-1 flex-col gap-2">
            <Skeleton className="h-3.5 w-2/5" />
            <Skeleton className="h-3 w-1/4" />
          </span>
          <Skeleton className="h-3.5 w-16" />
        </li>
      ))}
    </ul>
  );
}

export function ErrorText({ error, className = '' }) {
  const msg = errorMessage(error);
  if (!msg) return null;
  return <p role="alert" className={`text-[14px] font-medium text-loss ${className}`}>{msg}</p>;
}

/** An inline message with a tone. */
export function Notice({ tone = 'info', icon: Icon, children, className = '' }) {
  const tones = {
    info: 'bg-accent-soft text-ink',
    warn: 'bg-warn-soft text-ink',
    loss: 'bg-loss-soft text-ink',
    gain: 'bg-gain-soft text-ink',
  };
  const iconTone = { info: 'text-accent-text', warn: 'text-warn', loss: 'text-loss', gain: 'text-gain' }[tone];
  return (
    <div className={`flex items-start gap-2.5 rounded-md px-3.5 py-3 text-[14px] leading-snug ${tones[tone]} ${className}`}>
      {Icon && <Icon className={`mt-px size-4 shrink-0 ${iconTone}`} aria-hidden />}
      <div className="min-w-0 flex-1">{children}</div>
    </div>
  );
}

/** A status: a small dot and a word. Color is never the only signal. */
export function Status({ tone = 'neutral', children, className = '' }) {
  const dot = { neutral: 'bg-muted', info: 'bg-accent-text', gain: 'bg-gain', loss: 'bg-loss', warn: 'bg-warn', caramel: 'bg-caramel' }[tone];
  const text = { neutral: 'text-muted', info: 'text-accent-text', gain: 'text-gain', loss: 'text-loss', warn: 'text-warn', caramel: 'text-caramel' }[tone];
  return (
    <span className={`inline-flex items-center gap-1.5 text-[13px] font-semibold whitespace-nowrap ${text} ${className}`}>
      <span aria-hidden className={`size-1.5 rounded-full ${dot}`} />{children}
    </span>
  );
}

/* ---------- Money ---------- */

/**
 * An amount in cents. `signed` adds + / − and colors gains; the sign is always
 * written out, so meaning never rests on color alone.
 */
export function Money({ cents, signed = false, tone, className = '' }) {
  const n = cents ?? 0;
  const text = signed
    ? `${n > 0 ? '+' : n < 0 ? '−' : ''}${formatMoney(Math.abs(n))}`
    : formatMoney(n);
  const color = tone ?? (signed ? (n > 0 ? 'text-gain' : 'text-ink') : '');
  return <span className={`money ${color} ${className}`}>{text}</span>;
}

/* ---------- People and Bo ---------- */

// Avatar colors: a small set that sits with cobalt and Bo's caramel, never neon.
const AVATAR = ['#315cec', '#b8642a', '#1f8a70', '#7a52cc', '#c0437a', '#2f7a9a'];

export function Avatar({ name = '?', size = 40, className = '' }) {
  const initial = name.trim().charAt(0).toUpperCase() || '?';
  let h = 0;
  for (const c of name) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return (
    <span aria-hidden className={`grid shrink-0 place-items-center rounded-full font-semibold text-white ${className}`}
      style={{ width: size, height: size, fontSize: Math.round(size * 0.42), background: AVATAR[h % AVATAR.length] }}>
      {initial}
    </span>
  );
}

/** A round icon well for things that aren't people (chores, the store, savings). */
export function Glyph({ icon: Icon, tone = 'neutral', size = 36, className = '' }) {
  const tones = {
    neutral: 'bg-surface-2 text-ink-2',
    accent: 'bg-accent-soft text-accent-text',
    gain: 'bg-gain-soft text-gain',
    caramel: 'bg-caramel-soft text-caramel',
  };
  return (
    <span aria-hidden className={`grid shrink-0 place-items-center rounded-full ${tones[tone]} ${className}`} style={{ width: size, height: size }}>
      <Icon style={{ width: size * 0.46, height: size * 0.46 }} strokeWidth={2} />
    </span>
  );
}

/**
 * Bo the bull. Poses: waving, cheer, celebrating, card, chores, saving,
 * thinking, tossing, shrug, sleeping, worried, peeking (head only).
 * Decorative by default (alt=""), so screen readers skip him.
 */
export function Mascot({ pose = 'waving', size = 120, alt = '', className = '', eager = false }) {
  const height = pose === 'peeking' ? Math.round((size * 345) / 512) : size;
  return (
    <img src={`/bo/${pose}.webp`} width={size} height={height} alt={alt} draggable={false}
      loading={eager ? 'eager' : 'lazy'} decoding="async" className={`select-none ${className}`} />
  );
}

/* ---------- Forms ---------- */

export function Field({ label, hint, error, children, className = '' }) {
  return (
    <label className={`flex flex-col gap-1.5 ${className}`}>
      <span className="text-[13px] font-semibold text-ink-2">{label}</span>
      {children}
      {hint && !error && <span className="text-[13px] text-muted">{hint}</span>}
      {error && <span role="alert" className="text-[13px] font-medium text-loss">{error}</span>}
    </label>
  );
}

export function TextInput({ label, hint, ...rest }) {
  return <Field label={label} hint={hint}><input className="field" {...rest} /></Field>;
}

/** Dollar amount field; value is the text, parse with parseCents. */
export function AmountInput({ label = 'Amount', value, onChange, autoFocus, hint, large = false }) {
  return (
    <Field label={label} hint={hint}>
      <div className={`field flex items-baseline gap-1 focus-within:border-accent-text focus-within:ring-3 focus-within:ring-accent-soft ${large ? 'py-3' : ''}`}>
        <span className={`text-muted ${large ? 'money-display text-[28px]' : ''}`}>$</span>
        <input inputMode="decimal" autoFocus={autoFocus} value={value} placeholder="0.00" autoComplete="off"
          onChange={(e) => onChange(sanitizeAmount(e.target.value))}
          className={`w-full bg-transparent outline-none placeholder:text-muted/60 ${large ? 'money-display text-[34px]' : 'money'}`} />
      </div>
    </Field>
  );
}

export function Segmented({ value, onChange, options, label, size = 'md' }) {
  return (
    <div role="radiogroup" aria-label={label} className="flex rounded-md border border-line bg-surface-2 p-0.5">
      {options.map(([v, text]) => (
        <button key={v} type="button" role="radio" aria-checked={value === v} onClick={() => onChange(v)}
          className={`${size === 'sm' ? 'h-8 text-[13px]' : 'h-9 text-[14px]'} min-w-0 flex-auto truncate rounded-[10px] px-2 font-semibold whitespace-nowrap transition-colors sm:px-3 duration-150 ${value === v ? 'bg-surface text-ink shadow-[0_1px_2px_rgb(0_0_0/0.15)] ring-1 ring-line-strong' : 'text-muted hover:text-ink'}`}>
          {text}
        </button>
      ))}
    </div>
  );
}

export function Toggle({ checked, onChange, label, hint, disabled }) {
  const id = useId();
  return (
    <div className="flex items-center justify-between gap-4 py-1.5">
      <label htmlFor={id} className="flex flex-col">
        <span className="text-[15px] font-semibold">{label}</span>
        {hint && <span className="text-[13px] text-muted">{hint}</span>}
      </label>
      <button id={id} type="button" role="switch" aria-checked={checked} disabled={disabled}
        onClick={() => onChange(!checked)}
        className={`relative h-6 w-10 shrink-0 rounded-full border transition-colors duration-150 ${checked ? 'border-accent bg-accent' : 'border-control bg-surface-2'} disabled:opacity-50`}>
        <span className={`absolute top-[2px] size-[18px] rounded-full bg-white shadow-sm transition-[left] duration-150 ${checked ? 'left-[18px]' : 'left-[2px]'}`} />
      </button>
    </div>
  );
}

/* ---------- Dialogs ---------- */

/**
 * A centered dialog on wide screens, a bottom sheet on phones. Uses <dialog>,
 * so focus is trapped and returned, and Escape closes it.
 */
export function Modal({ open, onClose, title, description, children, wide = false, footer }) {
  const ref = useRef(null);
  const titleId = useId();
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) d.showModal();
    if (!open && d.open) d.close();
  }, [open]);
  return (
    <dialog ref={ref} aria-labelledby={titleId}
      onCancel={(e) => { e.preventDefault(); onClose?.(); }}
      onClick={(e) => { if (e.target === ref.current) onClose?.(); }}
      className={`m-0 mt-auto max-h-[92dvh] w-full max-w-none overflow-hidden rounded-t-xl border border-line bg-surface p-0 text-ink shadow-lift sm:m-auto sm:rounded-xl ${wide ? 'sm:max-w-xl' : 'sm:max-w-[440px]'}`}>
      {open && (
        <div className="animate-sheet flex max-h-[92dvh] flex-col sm:animate-pop">
          <span aria-hidden className="mx-auto mt-2 h-1 w-9 rounded-full bg-line-strong sm:hidden" />
          <header className="flex items-start justify-between gap-4 px-5 pt-3 pb-1 sm:px-6 sm:pt-5">
            <div className="min-w-0 pt-1">
              <h2 id={titleId} className="title text-[22px]">{title}</h2>
              {description && <p className="mt-1 text-[14px] text-muted">{description}</p>}
            </div>
            {onClose && <IconButton label="Close" onClick={onClose} className="-mr-2"><X className="size-5" /></IconButton>}
          </header>
          <div className="overflow-y-auto px-5 pt-3 pb-[max(1.25rem,env(safe-area-inset-bottom))] sm:px-6 sm:pb-6">{children}</div>
          {footer}
        </div>
      )}
    </dialog>
  );
}

/** Empty and error screens: Bo, a plain sentence, and what to do next. */
export function EmptyState({ title, body, pose = 'sleeping', children, compact = false }) {
  return (
    <div className={`flex flex-col items-center text-center ${compact ? 'gap-2 px-4 py-6' : 'gap-3 px-6 py-10'}`}>
      <Mascot pose={pose} size={compact ? 72 : 96} />
      <p className="text-[16px] font-semibold">{title}</p>
      {body && <p className="max-w-sm text-[14px] text-muted">{body}</p>}
      {children && <div className="mt-1 flex flex-wrap justify-center gap-2">{children}</div>}
    </div>
  );
}

/** A page heading with an optional action, the same on every screen. */
export function PageHeader({ title, subtitle, action }) {
  return (
    <header className="flex flex-wrap items-end justify-between gap-x-4 gap-y-3">
      <div className="min-w-0">
        <h1 className="title text-[28px] lg:text-[32px]">{title}</h1>
        {subtitle && <p className="mt-1 text-[14px] text-muted">{subtitle}</p>}
      </div>
      {action}
    </header>
  );
}
