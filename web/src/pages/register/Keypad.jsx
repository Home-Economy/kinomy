import { useState } from 'react';
import { Delete } from 'lucide-react';
import { formatMoney } from '../../lib/money.js';

const KEYS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '00', '0', 'del'];

/** Type an amount like a card terminal: digits fill in from the cents. */
export default function Keypad({ cents, onChange, note, onNote }) {
  const [popKey, setPopKey] = useState(0);
  const [shakeKey, setShakeKey] = useState(0);

  const press = (k) => {
    if (k === 'del') {
      if (cents > 0) {
        onChange(Math.floor(cents / 10));
        setPopKey((n) => n + 1);
      }
      return;
    }
    const next = Number(String(cents) + k);
    if (next <= 100000) {
      if (next !== cents) {
        onChange(next);
        setPopKey((n) => n + 1);
      }
    } else {
      setShakeKey((n) => n + 1);
    }
  };
  return (
    <div className="mx-auto flex w-full max-w-sm flex-col gap-4">
      <div key={shakeKey} className={shakeKey ? 'animate-shake' : ''}>
        <p key={popKey} className={`display motion-digit-pop text-center text-[64px] tabular-nums transition-colors ${cents === 0 ? 'text-muted' : 'text-ink'}`} aria-live="polite">
          {formatMoney(cents)}
        </p>
      </div>
      <input className="field text-center" value={note} maxLength={60} placeholder="What's it for? (optional)"
        aria-label="Note" onChange={(e) => onNote(e.target.value)} />
      <div className="grid grid-cols-3 gap-3">
        {KEYS.map((k) => (
          <button key={k} type="button" onClick={() => press(k)} aria-label={k === 'del' ? 'Delete' : k}
            className="grid h-16 place-items-center rounded-tile bg-surface ring-1 ring-inset ring-edge text-[26px] font-semibold transition hover:bg-surface-2 active:scale-[0.93]">
            {k === 'del' ? <Delete className="size-6" /> : k}
          </button>
        ))}
      </div>
    </div>
  );
}
