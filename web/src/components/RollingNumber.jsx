// A number whose digits roll to their new value, like an odometer, and that
// briefly turns green when it goes up and red when it goes down.
//
//   <RollingNumber value={cents} format={formatMoney} pulse />
//
// value is a number (used for the up/down direction); format turns it into the
// text shown. Digits are matched from the right, so "$9.99" -> "$10.01" keeps
// the cents in place and the new tens digit slides in. Reduced motion turns
// the roll into an instant change (index.css).
import { memo, useEffect, useRef, useState } from 'react';

const DIGITS = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];

export default memo(function RollingNumber({ value, format = String, pulse = false, className = '', prefix = null, suffix = null, splitCents = false }) {
  const text = Number.isFinite(value) ? format(value) : format(value ?? 0);
  const prev = useRef(value);
  const [flash, setFlash] = useState(null); // 'up' | 'down'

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
                ? <Digit key={`d${key}`} digit={Number(c)} />
                : <span key={`s${key}`} className="rolling-char">{c}</span>;
            })}
          </span>
        ))}
      </span>
      {suffix}
    </span>
  );
});

const Digit = memo(function Digit({ digit }) {
  return (
    <span className="rolling-digit relative inline-block overflow-hidden">
      <span className="invisible">0</span>
      <span className="rolling-column absolute inset-x-0 top-0 flex flex-col" style={{ transform: `translateY(-${digit * 10}%)` }}>
        {DIGITS.map((d) => <span key={d}>{d}</span>)}
      </span>
    </span>
  );
});
