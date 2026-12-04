// Search stocks and coins by symbol or name.
import { useEffect, useRef, useState } from 'react';
import { Search } from 'lucide-react';
import { rpc } from '../../lib/api.js';
import { formatPct, formatPrice, seedQuote, tone } from '../../lib/market.js';

export default function SymbolSearch({ familyId, onPick, placeholder = 'Search stocks and crypto' }) {
  const [query, setQuery] = useState('');
  const [results, setResults] = useState(null);
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);
  const ref = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    let alive = true;
    const t = setTimeout(() => {
      rpc('market_search', { family_id: familyId, query: query.slice(0, 40) })
        .then((r) => { if (alive) { r.results.forEach(seedQuote); setResults(r.results); setActive(0); } })
        .catch(() => { if (alive) setResults([]); });
    }, 200);
    return () => { alive = false; clearTimeout(t); };
  }, [familyId, query, open]);

  useEffect(() => {
    if (!open) return undefined;
    const close = (e) => { if (!ref.current?.contains(e.target)) setOpen(false); };
    document.addEventListener('pointerdown', close);
    return () => document.removeEventListener('pointerdown', close);
  }, [open]);

  const pick = (r) => {
    onPick(r.symbol, r);
    setQuery('');
    setOpen(false);
  };

  return (
    <div ref={ref} className="relative">
      <label className="flex items-center gap-2 rounded-field bg-surface-2 px-3 py-2 focus-within:ring-2 ring-accent-text">
        <Search className="size-4 text-muted" />
        <input value={query} placeholder={placeholder} aria-label="Search symbols" maxLength={40}
          onFocus={() => setOpen(true)}
          onChange={(e) => { setQuery(e.target.value); setOpen(true); }}
          onKeyDown={(e) => {
            if (!results?.length) return;
            if (e.key === 'ArrowDown') { e.preventDefault(); setActive((a) => Math.min(a + 1, results.length - 1)); }
            if (e.key === 'ArrowUp') { e.preventDefault(); setActive((a) => Math.max(a - 1, 0)); }
            if (e.key === 'Enter') { e.preventDefault(); pick(results[active]); }
            if (e.key === 'Escape') setOpen(false);
          }}
          className="w-full bg-transparent text-[14px] outline-none placeholder:text-muted/70" />
      </label>
      {open && results && (
        <ul className="absolute inset-x-0 top-11 z-30 max-h-80 overflow-y-auto rounded-field border border-divider bg-surface p-1 shadow-xl">
          {results.length === 0 && <li className="px-3 py-3 text-[14px] text-muted">No matches.</li>}
          {results.map((r, i) => {
            const pct = r.change_pct == null ? null : Number(r.change_pct);
            return (
              <li key={r.symbol}>
                <button type="button" onClick={() => pick(r)} onMouseEnter={() => setActive(i)}
                  className={`flex w-full items-center gap-3 rounded-lg px-3 py-2 text-left ${i === active ? 'bg-surface-2' : ''}`}>
                  <span className="min-w-0 flex-1">
                    <span className="text-[14px] font-semibold">{r.symbol}</span>
                    <span className="block truncate text-[12px] text-muted">{r.name}</span>
                  </span>
                  <span className="text-right text-[13px] tabular-nums">
                    {formatPrice(r.price)}
                    <span className={`block text-[11px] ${tone(pct)}`}>{formatPct(pct)}</span>
                  </span>
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
