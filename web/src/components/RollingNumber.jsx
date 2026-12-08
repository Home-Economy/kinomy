// A number whose digits roll to their new value, like an odometer, and that
// briefly turns green when it goes up and red when it goes down.
//
//   <RollingNumber value={cents} format={formatMoney} pulse />
//
// value is a number (used for the up/down direction); format turns it into the
// text shown. Digits are matched from the right, so "$9.99" -> "$10.01" keeps
// the cents in place and the new tens digit slides in. Reduced motion turns
// the roll into an instant change (index.css).
//
// Like Coinbase's prices, digits roll the way the number moved: up through
// the digits in between when it rises, down when it falls (9 -> 0 on a rise
// is one step up, not nine steps back). Each digit is a column of 0-9 three
// times over; it rolls within that strip, then quietly re-centres.
import { memo, useEffect, useLayoutEffect, useRef, useState } from 'react';

const DIGITS = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
const STRIP = [...DIGITS, ...DIGITS, ...DIGITS];
const reducedMotion = () => typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;

export default memo(function RollingNumber({ value, format = String, pulse = false, className = '', prefix = null, suffix = null, splitCents = false }) {
  const text = Number.isFinite(value) ? format(value) : format(value ?? 0);
  const prev = useRef(value);
  const [flash, setFlash] = useState(null); // 'up' | 'down'
  // Which way the digits roll: the direction of the latest change.
  const [track, setTrack] = useState({ value, dir: 1 });
  if (!Object.is(value, track.value)) {
    setTrack({ value, dir: Number.isFinite(value) && Number.isFinite(track.value) && value < track.value ? -1 : 1 });
  }

  useEffect(() => {
    const before = prev.current;
    prev.current = value;
    if (!pulse || !Number.isFinite(before) || !Number.isFinite(value) || before === value) return undefined;
    setFlash(value > before ? 'up' : 'down');
    const t = setTimeout(() => setFlash(null), 900);
    return () => clearTimeout(t);
  }, [value, pulse]);

  const chars = [...text];
  // splitCents: everything from the decimal point on steps down (.money-fraction).
  const dot = splitCents ? text.lastIndexOf('.') : -1;
  const tone = flash === 'up' ? 'text-gain' : flash === 'down' ? 'text-loss' : '';
  return (
    <span className={`rolling inline-flex items-baseline whitespace-pre tabular-nums transition-colors duration-700 ${tone} ${className}`}>
      <span className="sr-only">{text}</span>
      {prefix}
      <span aria-hidden="true" className="inline-flex items-baseline">
        {(dot < 0 ? [chars] : [chars.slice(0, dot), chars.slice(dot)]).map((part, p) => (
          <span key={p} className={`inline-flex ${p ? 'money-fraction' : ''}`}>
            {part.map((c, i) => {
              const key = chars.length - (p ? dot + i : i); // from the right
              return DIGITS.includes(c)
                ? <Digit key={`d${key}`} digit={Number(c)} dir={track.dir} />
                : <span key={`s${key}`} className="rolling-char">{c}</span>;
            })}
          </span>
        ))}
      </span>
      {suffix}
    </span>
  );
});

const shift = (pos) => `translateY(${(-pos * 100) / STRIP.length}%)`;

const Digit = memo(function Digit({ digit, dir }) {
  const col = useRef(null);
  const [start] = useState(() => 10 + digit); // middle copy of 0-9
  const pos = useRef(start);

  // Re-centre on the middle copy without animating, once a roll ends.
  const settle = () => {
    const el = col.current;
    const mid = 10 + (pos.current % 10);
    if (!el || mid === pos.current) return;
    pos.current = mid;
    el.style.transition = 'none';
    el.style.transform = shift(mid);
    void el.offsetHeight; // apply the jump before turning transitions back on
    el.style.transition = '';
  };

  useLayoutEffect(() => {
    const el = col.current;
    if (!el || pos.current % 10 === digit) return;
    if (reducedMotion()) {
      pos.current = 10 + digit;
      el.style.transform = shift(pos.current);
      return;
    }
    const from = pos.current % 10;
    const step = dir < 0 ? -((from - digit + 10) % 10) : (digit - from + 10) % 10;
    // A second change mid-roll could run off the strip: re-centre first.
    if (pos.current + step < 0 || pos.current + step >= STRIP.length) settle();
    pos.current += step;
    el.style.transform = shift(pos.current);
  }, [digit, dir]);

  return (
    <span className="rolling-digit relative inline-block overflow-hidden">
      <span className="invisible">0</span>
      <span ref={col} onTransitionEnd={settle} className="rolling-column absolute inset-x-0 top-0 flex flex-col" style={{ transform: shift(start) }}>
        {STRIP.map((d, i) => <span key={i}>{d}</span>)}
      </span>
    </span>
  );
});
