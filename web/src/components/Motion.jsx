import { useEffect, useRef, useState } from 'react';
import { ArrowRight, Check, ChevronsRight, Loader2, Send, Zap } from 'lucide-react';
import { Avatar, Button } from './ui.jsx';
import { formatMoney, parseCents, signedMoney } from '../lib/money.js';

const MAX_CENTS = 999_999_999;

function prefersReducedMotion() {
  return typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
}

/** Smoothly counts between cent values on mount/update (instant under reduced motion). */
export function AnimatedMoney({ cents, from, signed = false, duration = 420, className = '', splitCents = false }) {
  const target = cents ?? 0;
  const reduced = prefersReducedMotion();
  const [shown, setShown] = useState(() => (from != null && !reduced ? from : target));
  const currentRef = useRef(shown);

  useEffect(() => {
    if (reduced) {
      currentRef.current = target;
      return;
    }
    const startVal = currentRef.current;
    if (startVal === target) return;
    let raf = 0;
    const t0 = performance.now();
    const step = (now) => {
      const p = Math.min(1, (now - t0) / duration);
      const ease = 1 - Math.pow(1 - p, 3);
      const val = Math.round(startVal + (target - startVal) * ease);
      currentRef.current = val;
      setShown(val);
      if (p < 1) raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, [target, duration, reduced]);

  const displayed = reduced ? target : shown;
  const text = signed ? signedMoney(displayed) : formatMoney(displayed);
  // splitCents: the cents step down (.money-fraction), like ui.jsx's Money.
  const dot = splitCents ? text.lastIndexOf('.') : -1;
  if (dot < 0) return <span className={`tabular-nums ${className}`}>{text}</span>;
  return (
    <span className={`tabular-nums ${className}`} aria-label={signed ? signedMoney(target) : formatMoney(target)}>
      <span aria-hidden="true">{text.slice(0, dot)}<span className="money-fraction">{text.slice(dot)}</span></span>
    </span>
  );
}

/**
 * Cash App / card-terminal amount input: digits fill right-to-left from cents
 * (type 5 -> $0.05 -> 2 -> $0.52 -> 5 -> $5.25), Backspace shifts right.
 */
export function CentsDisplayInput({
  cents,
  onChange,
  maxCents = MAX_CENTS,
  overLimit = false,
  autoFocus = false,
  hint,
  presets = [500, 1000, 2000, 5000],
}) {
  const inputRef = useRef(null);
  const [popKey, setPopKey] = useState(0);
  const [shakeKey, setShakeKey] = useState(0);
  const [focused, setFocused] = useState(false);

  useEffect(() => {
    if (autoFocus) inputRef.current?.focus();
  }, [autoFocus]);

  function bump() {
    setShakeKey((k) => k + 1);
  }

  function applyNext(next) {
    if (next > maxCents) {
      bump();
      return;
    }
    if (next !== cents) {
      onChange(next);
      setPopKey((k) => k + 1);
    }
  }

  function onKeyDown(e) {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (/^\d$/.test(e.key)) {
      e.preventDefault();
      applyNext(cents * 10 + Number(e.key));
    } else if (e.key === 'Backspace') {
      e.preventDefault();
      if (cents > 0) applyNext(Math.floor(cents / 10));
    } else if (e.key === 'Delete') {
      e.preventDefault();
      applyNext(0);
    }
  }

  // Handles mobile virtual keyboards (both typing and Backspace) cleanly
  function onInput(e) {
    const digits = e.target.value.replace(/\D/g, '');
    if (!digits) {
      applyNext(0);
      return;
    }
    const next = Number(digits);
    if (next > maxCents) {
      bump();
      return;
    }
    applyNext(next);
  }

  function onPaste(e) {
    e.preventDefault();
    const pasted = parseCents(e.clipboardData.getData('text'));
    if (pasted != null && pasted >= 0) applyNext(Math.min(pasted, maxCents));
  }

  return (
    <div className="flex flex-col items-center gap-3">
      <div
        role="group"
        aria-label="Amount"
        onClick={() => inputRef.current?.focus()}
        className={`relative flex w-full cursor-text flex-col items-center rounded-tile bg-surface-2/70 px-4 py-5 transition-colors ${focused ? 'ring-2 ring-accent-text' : 'hover:bg-surface-2'}`}
      >
        <input
          ref={inputRef}
          type="text"
          inputMode="numeric"
          aria-label="Amount in dollars and cents"
          value={cents === 0 ? '' : String(cents)}
          onKeyDown={onKeyDown}
          onChange={onInput}
          onPaste={onPaste}
          onFocus={() => setFocused(true)}
          onBlur={() => setFocused(false)}
          className="sr-only"
        />
        <div key={shakeKey} className={shakeKey ? 'animate-shake' : ''}>
          <p
            key={popKey}
            aria-live="polite"
            className={`display motion-digit-pop text-[48px] tabular-nums transition-colors sm:text-[54px] ${
              overLimit ? 'text-loss' : cents === 0 ? 'text-muted' : 'text-ink'
            }`}
          >
            {formatMoney(cents)}
          </p>
        </div>
        <p className={`mt-1 text-[13px] font-medium transition-colors ${overLimit ? 'text-loss' : 'text-muted'}`}>
          {overLimit ? "That's more than you have." : hint ?? (cents === 0 ? 'Type digits — fills from cents' : 'Backspace to undo')}
        </p>
      </div>

      {presets && presets.length > 0 && (
        <div className="flex flex-wrap justify-center gap-2">
          {presets.map((p) => {
            const active = cents === p;
            return (
              <button
                key={p}
                type="button"
                onClick={() => {
                  onChange(p);
                  setPopKey((k) => k + 1);
                  inputRef.current?.focus();
                }}
                className={`rounded-full px-3.5 py-1.5 text-[14px] font-semibold tabular-nums transition active:scale-95 ${
                  active ? 'bg-accent text-white' : 'bg-surface-2 text-ink hover:bg-[#2c3449]'
                }`}
              >
                {formatMoney(p).replace('.00', '')}
              </button>
            );
          })}
          {cents > 0 && (
            <button
              type="button"
              onClick={() => {
                onChange(0);
                setPopKey((k) => k + 1);
                inputRef.current?.focus();
              }}
              className="rounded-full px-3 py-1.5 text-[13px] font-semibold text-muted transition hover:bg-surface-2 hover:text-ink active:scale-95"
            >
              Clear
            </button>
          )}
        </div>
      )}
    </div>
  );
}

const SLIDE_TONE = {
  accent: { fill: 'bg-accent', thumb: 'bg-accent', glow: 'shadow-[0_0_20px_rgb(51_102_255/0.45)]' },
  caramel: { fill: 'bg-caramel', thumb: 'bg-caramel', glow: 'shadow-[0_0_20px_rgb(217_131_63/0.45)]' },
  gain: { fill: 'bg-gain', thumb: 'bg-gain', glow: 'shadow-[0_0_20px_rgb(52_211_153/0.45)]' },
};

/**
 * Interactive drag-to-pay control (mouse + touch) with keyboard Enter/Space support.
 */
export function SlideToPay({
  label,
  busyLabel = 'Sending…',
  disabled = false,
  busy = false,
  tone = 'accent',
  icon = 'arrow',
  onConfirm,
}) {
  const trackRef = useRef(null);
  const dragRef = useRef({ active: false, startX: 0, maxX: 244, x: 0 });
  const [trackMax, setTrackMax] = useState(244);
  const [offsetX, setOffsetX] = useState(0);
  const [dragging, setDragging] = useState(false);
  const [locked, setLocked] = useState(false);

  const isRunning = busy || locked;
  const progress = isRunning ? 1 : Math.min(1, Math.max(0, offsetX / Math.max(1, trackMax)));
  const palette = SLIDE_TONE[tone] ?? SLIDE_TONE.accent;

  const Icon = icon === 'send' ? Send : icon === 'zap' ? Zap : ArrowRight;

  useEffect(() => {
    const el = trackRef.current;
    if (!el || typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver((entries) => {
      const width = entries[0]?.contentRect.width ?? 300;
      setTrackMax(Math.max(1, width - 56));
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  function trigger() {
    if (disabled || isRunning) return;
    const nextMax = Math.max(1, (trackRef.current?.clientWidth ?? 300) - 56);
    setTrackMax(nextMax);
    setLocked(true);
    setOffsetX(nextMax);
    Promise.resolve(onConfirm?.()).finally(() => {
      setTimeout(() => {
        setLocked(false);
        setOffsetX(0);
      }, 150);
    });
  }

  function onPointerDown(e) {
    if (disabled || isRunning) return;
    const nextMax = Math.max(1, (trackRef.current?.clientWidth ?? 300) - 56);
    setTrackMax(nextMax);
    e.currentTarget.setPointerCapture(e.pointerId);
    dragRef.current = { active: true, startX: e.clientX - offsetX, maxX: nextMax, x: offsetX };
    setDragging(true);
  }

  function onPointerMove(e) {
    if (!dragRef.current.active) return;
    const next = Math.min(dragRef.current.maxX, Math.max(0, e.clientX - dragRef.current.startX));
    dragRef.current.x = next;
    setOffsetX(next);
  }

  function onPointerUp(e) {
    if (!dragRef.current.active) return;
    dragRef.current.active = false;
    setDragging(false);
    try { e.currentTarget.releasePointerCapture(e.pointerId); } catch { /* ignore */ }
    if (dragRef.current.x / dragRef.current.maxX >= 0.8) {
      trigger();
    } else {
      setOffsetX(0);
    }
  }

  function onKeyDown(e) {
    if (disabled || isRunning) return;
    if (e.key === 'Enter' || e.key === ' ' || e.key === 'ArrowRight') {
      e.preventDefault();
      trigger();
    }
  }

  return (
    <div
      ref={trackRef}
      role="button"
      tabIndex={disabled ? -1 : 0}
      aria-disabled={disabled || isRunning}
      aria-label={isRunning ? busyLabel : `${label}. Slide right or press Enter to confirm.`}
      onKeyDown={onKeyDown}
      className={`relative flex h-14 w-full select-none items-center overflow-hidden rounded-full bg-surface-2 p-1 ring-1 ring-white/5 transition-opacity ${
        disabled ? 'opacity-45' : 'opacity-100'
      }`}
    >
      {/* Progressive fill behind thumb */}
      <div
        aria-hidden
        className={`pointer-events-none absolute inset-y-0 left-0 rounded-full ${locked ? 'bg-gain' : palette.fill} ${
          dragging ? '' : 'transition-[width,opacity,background-color] duration-300 ease-out'
        }`}
        style={{
          width: `calc(${offsetX}px + 56px)`,
          opacity: disabled ? 0.1 : 0.22 + 0.78 * progress,
        }}
      />

      {/* Centered prompt label */}
      <div
        className="pointer-events-none relative z-10 flex w-full items-center justify-center gap-1.5 pr-4 pl-14 text-[15px] font-semibold"
        style={{ opacity: isRunning ? 1 : Math.max(0, 1 - progress * 1.9) }}
      >
        {isRunning ? (
          <span className="flex items-center gap-2 text-white">
            <Loader2 className="size-4 animate-spin" />
            {busyLabel}
          </span>
        ) : (
          <>
            <span className={disabled ? 'text-muted' : 'motion-shimmer text-ink'}>{label}</span>
            {!disabled && <ChevronsRight className="motion-chevron size-4 shrink-0 text-muted" />}
          </>
        )}
      </div>

      {/* Draggable thumb */}
      {!busy && (
        <div
          onPointerDown={onPointerDown}
          onPointerMove={onPointerMove}
          onPointerUp={onPointerUp}
          onPointerCancel={onPointerUp}
          style={{ transform: `translateX(${offsetX}px)` }}
          className={`absolute top-1 left-1 z-20 grid size-12 touch-none place-items-center rounded-full text-white ${
            disabled ? 'cursor-default bg-surface text-muted' : 'cursor-grab active:cursor-grabbing'
          } ${!disabled && (locked ? 'bg-white text-gain' : `${palette.thumb} ${palette.glow}`)} ${
            dragging ? 'scale-105' : 'transition-transform duration-300 ease-out'
          }`}
        >
          {locked ? <Check className="size-5 text-gain" strokeWidth={3} /> : <Icon className="size-5" />}
        </div>
      )}
    </div>
  );
}

const SPARKS = Array.from({ length: 18 }, (_, i) => {
  const angle = (i / 18) * Math.PI * 2 + Math.sin(i * 3.1) * 0.15;
  const dist = 62 + Math.abs(Math.cos(i * 2.3)) * 54;
  const colors = ['bg-gain', 'bg-accent-text', 'bg-caramel', 'bg-white'];
  return {
    dx: `${Math.round(Math.cos(angle) * dist)}px`,
    dy: `${Math.round(Math.sin(angle) * dist + 14)}px`,
    rot: `${(i % 2 ? 1 : -1) * (120 + (i % 4) * 45)}deg`,
    pill: i % 3 === 0,
    color: colors[i % colors.length],
    delay: `${(i % 5) * 20}ms`,
  };
});

/** Celebratory receipt with drawn checkmark / plane, ripple rings, spark burst, and count-up amount. */
export function PaymentCelebration({
  amountCents,
  subtitle,
  memo,
  fromName,
  toName,
  variant = 'pay',
  onDone,
  doneLabel = 'Done',
}) {
  const isRequest = variant === 'request';
  const ringBorder = isRequest ? 'border-accent-text/50' : 'border-gain/50';
  const badgeBg = isRequest ? 'bg-accent/20 text-accent-text' : 'bg-gain/15 text-gain';
  const dotBg = isRequest ? 'bg-accent-text' : 'bg-gain';

  return (
    <div className="flex flex-col items-center gap-4 py-4 text-center">
      {/* Animated badge + ripple rings + geometric spark burst */}
      <div className="relative grid size-28 place-items-center">
        <span aria-hidden className={`motion-ripple pointer-events-none absolute size-20 rounded-full border-2 ${ringBorder}`} />
        <span aria-hidden className={`motion-ripple pointer-events-none absolute size-20 rounded-full border-2 ${ringBorder}`} style={{ animationDelay: '160ms' }} />
        {SPARKS.map((s, idx) => (
          <span
            key={idx}
            aria-hidden
            className={`motion-spark pointer-events-none absolute rounded-full ${s.color} ${s.pill ? 'h-2.5 w-1.5' : 'size-2'}`}
            style={{ '--dx': s.dx, '--dy': s.dy, '--rot': s.rot, animationDelay: s.delay }}
          />
        ))}
        <span className={`motion-spring-pop relative z-10 grid size-20 place-items-center rounded-full ${badgeBg}`}>
          {isRequest ? (
            <Send className="motion-plane size-9" strokeWidth={2.4} />
          ) : (
            <svg viewBox="0 0 36 36" className="size-10" fill="none" aria-hidden>
              <path
                d="M8 18.5L15 25.5L28 11.5"
                stroke="currentColor"
                strokeWidth="3.5"
                strokeLinecap="round"
                strokeLinejoin="round"
                className="motion-check-draw"
              />
            </svg>
          )}
        </span>
      </div>

      <p className="display motion-rise text-[46px]" style={{ animationDelay: '70ms' }}>
        <AnimatedMoney cents={amountCents} from={0} duration={560} />
      </p>

      <p className="motion-rise text-[16px] text-muted" style={{ animationDelay: '140ms' }}>
        {subtitle}
      </p>

      {memo && (
        <p className="motion-rise rounded-full bg-surface-2 px-4 py-1.5 text-[14px] font-medium text-ink" style={{ animationDelay: '180ms' }}>
          &ldquo;{memo}&rdquo;
        </p>
      )}

      {fromName && toName && (
        <div className="motion-rise mt-1 flex items-center gap-3 rounded-full bg-surface-2/80 px-4 py-2" style={{ animationDelay: '210ms' }}>
          <Avatar name={fromName} size={30} />
          <span className="flex items-center gap-1.5" aria-hidden>
            {[0, 1, 2].map((i) => (
              <span key={i} className={`motion-flow-dot size-1.5 rounded-full ${dotBg}`} style={{ animationDelay: `${i * 180}ms` }} />
            ))}
            <ArrowRight className={`size-3.5 ${isRequest ? 'text-accent-text' : 'text-gain'}`} />
          </span>
          <Avatar name={toName} size={30} />
        </div>
      )}

      <Button className="motion-rise mt-3 w-full" style={{ animationDelay: '260ms' }} onClick={onDone}>
        {doneLabel}
      </Button>
    </div>
  );
}
