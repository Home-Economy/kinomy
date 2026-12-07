import { Delete } from 'lucide-react';
import { formatMoney } from '../../lib/money.js';

const KEYS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '00', '0', 'del'];

/** Type an amount like a card terminal: digits fill in from the cents. */
export default function Keypad({ cents, onChange, note, onNote }) {
  const press = (k) => {
    if (k === 'del') return onChange(Math.floor(cents / 10));
    const next = Number(String(cents) + k);
    if (next <= 100000) onChange(next);
  };
  return (
    <div className="mx-auto flex w-full max-w-sm flex-col gap-4">
      <p className="display text-center text-[64px] tabular-nums" aria-live="polite">{formatMoney(cents)}</p>
      <input className="field text-center" value={note} maxLength={60} placeholder="What's it for? (optional)"
        aria-label="Note" onChange={(e) => onNote(e.target.value)} />
      <div className="grid grid-cols-3 gap-3">
        {KEYS.map((k) => (
          <button key={k} type="button" onClick={() => press(k)} aria-label={k === 'del' ? 'Delete' : k}
            className="grid h-16 place-items-center rounded-tile bg-surface ring-1 ring-inset ring-edge text-[26px] font-semibold transition hover:bg-surface-2 active:scale-95">
            {k === 'del' ? <Delete className="size-6" /> : k}
          </button>
        ))}
      </div>
    </div>
  );
}
