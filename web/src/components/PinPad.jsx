import { useEffect, useState } from 'react';
import { Delete } from 'lucide-react';

const KEYS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', 'del'];

/** Four dots and a keypad. Also takes the keyboard. Calls onComplete with the 4 digits. */
export function PinPad({ onComplete, busy = false, shake = 0, resetKey = 0 }) {
  const [pin, setPin] = useState('');

  // Cleared after a wrong PIN or between steps (a new resetKey).
  const [lastReset, setLastReset] = useState(resetKey);
  if (lastReset !== resetKey) {
    setLastReset(resetKey);
    setPin('');
  }

  function press(k) {
    if (busy) return;
    if (k === 'del') return setPin((p) => p.slice(0, -1));
    if (!/^\d$/.test(k) || pin.length >= 4) return;
    const next = pin + k;
    setPin(next);
    if (next.length === 4) onComplete(next);
  }

  useEffect(() => {
    function onKey(e) {
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      if (/^\d$/.test(e.key)) press(e.key);
      else if (e.key === 'Backspace') press('del');
      else return;
      e.preventDefault();
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  return (
    <div className="flex flex-col items-center gap-8">
      <div key={shake} className={`flex gap-4 ${shake ? 'animate-shake' : ''}`} aria-live="polite" aria-label={`${pin.length} of 4 digits entered`}>
        {[0, 1, 2, 3].map((i) => (
          <span key={i} className={`size-3.5 rounded-full border-2 transition-[background-color,border-color,transform] duration-100 ${i < pin.length ? 'scale-110 border-accent-text bg-accent-text' : 'border-control bg-transparent'}`} />
        ))}
      </div>
      <div className="grid grid-cols-3 gap-2.5">
        {KEYS.map((k, i) => k === '' ? <span key={i} /> : (
          <button key={i} type="button" onClick={() => press(k)} disabled={busy}
            aria-label={k === 'del' ? 'Delete' : k}
            className="money grid h-[60px] w-[76px] place-items-center rounded-lg bg-surface-2 text-[24px] font-semibold transition-[background-color,transform] duration-100 hover:bg-surface-3 active:scale-95 active:bg-surface-3 disabled:opacity-50">
            {k === 'del' ? <Delete className="size-6" /> : k}
          </button>
        ))}
      </div>
    </div>
  );
}
