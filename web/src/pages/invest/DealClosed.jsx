// The "deal closed" moment when a sell or cover fills (spotted by
// useClosedDeals.js, so a limit order that fills later celebrates too).
// Simple mode: DealClosed, a card that counts up what the deal made, with
// confetti and falling coins for a win and a calmer card for a loss.
// Advanced mode: DealToast, a small overlay that shows the result with a
// confetti burst and goes away by itself after a few seconds.
import { useEffect, useRef, useState } from 'react';
import { TrendingDown, TrendingUp } from 'lucide-react';
import { Button, Mascot } from '../../components/ui.jsx';
import { formatMoney } from '../../lib/money.js';
import { formatPrice, formatQty } from '../../lib/market.js';

const easeOut = (t) => 1 - (1 - t) ** 4;
const reduced = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches;

function useCountUp(target, ms = 1600) {
  const [value, setValue] = useState(0);
  const [done, setDone] = useState(false);
  useEffect(() => {
    if (reduced()) { setValue(target); setDone(true); return undefined; } // eslint-disable-line react-hooks/set-state-in-effect
    let raf;
    const start = performance.now();
    const tick = (now) => {
      const t = Math.min((now - start) / ms, 1);
      setValue(Math.round(target * easeOut(t)));
      if (t < 1) raf = requestAnimationFrame(tick);
      else setDone(true);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [target, ms]);
  return [value, done];
}

// Deterministic scatter, so render stays pure.
function rand(i, salt) {
  const x = Math.sin(i * 12.9898 + salt * 78.233) * 43758.5453;
  return x - Math.floor(x);
}
const CONFETTI_COLORS = ['#34d399', '#3366ff', '#f5c542', '#f472b6', '#7b9bff', '#d9833f'];
const CONFETTI = Array.from({ length: 70 }, (_, i) => {
  const angle = rand(i, 1) * Math.PI * 2;
  const dist = 140 + rand(i, 2) * 260;
  return {
    dx: `${Math.cos(angle) * dist}px`,
    dy: `${Math.sin(angle) * dist * 0.8 - 120}px`,
    rot: `${(rand(i, 3) - 0.5) * 1440}deg`,
    delay: `${rand(i, 4) * 0.15}s`,
    w: 6 + Math.round(rand(i, 5) * 6),
    h: 8 + Math.round(rand(i, 6) * 10),
    color: CONFETTI_COLORS[i % CONFETTI_COLORS.length],
    round: rand(i, 7) > 0.7,
  };
});
const COINS = Array.from({ length: 18 }, (_, i) => ({
  left: `${4 + rand(i, 8) * 92}%`,
  delay: `${0.3 + rand(i, 9) * 1.6}s`,
  dur: `${2.2 + rand(i, 10) * 1.6}s`,
  size: 22 + Math.round(rand(i, 11) * 18),
}));

export default function DealClosed({ order, onDone }) {
  const pnl = order.pnl_cents;
  const basis = order.pnl_basis_cents || 0;
  const win = pnl > 0;
  const loss = pnl < 0;
  const pct = basis > 0 ? (pnl / basis) * 100 : null;
  const [shown, done] = useCountUp(pnl);
  const ref = useRef(null);

  useEffect(() => {
    const d = ref.current;
    if (d && !d.open) d.showModal();
  }, []);

  const qty = formatQty(order.fill_quantity);
  const headline = win ? (pct != null && pct >= 20 ? 'Huge win!' : 'Deal closed in profit') : loss ? 'Deal closed' : 'Broke even';
  const action = order.side === 'cover' ? `Covered ${qty} ${order.symbol}` : `Sold ${qty} ${order.symbol}`;
  const ratio = basis > 0 ? Math.min(order.fill_cents / basis, 2) : 1;

  return (
    <dialog ref={ref} onCancel={(e) => { e.preventDefault(); onDone(); }} onClick={(e) => { if (e.target === ref.current) onDone(); }}
      aria-labelledby="deal-title"
      className="m-auto overflow-visible bg-transparent p-0 text-ink backdrop:bg-black/70 backdrop:backdrop-blur-md">
      {win && (
        <div aria-hidden className="pointer-events-none fixed inset-0 overflow-hidden">
          {COINS.map((c, i) => (
            <span key={i} className="deal-coin absolute top-0 grid place-items-center rounded-full font-display text-[#7a4b00]"
              style={{ left: c.left, width: c.size, height: c.size, fontSize: c.size * 0.55, animationDelay: c.delay, animationDuration: c.dur }}>$</span>
          ))}
        </div>
      )}
      <div className="deal-card relative w-[min(92vw,420px)] rounded-card bg-surface px-7 pt-6 pb-7 text-center">
        {win && (
          <div aria-hidden className="pointer-events-none absolute left-1/2 top-[42%]">
            {CONFETTI.map((c, i) => (
              <span key={i} className="deal-confetti absolute"
                style={{ '--dx': c.dx, '--dy': c.dy, '--rot': c.rot, animationDelay: c.delay, width: c.w, height: c.round ? c.w : c.h, background: c.color, borderRadius: c.round ? '999px' : '2px' }} />
            ))}
          </div>
        )}
        <Mascot pose={win ? 'celebrating' : loss ? 'shrug' : 'thinking'} size={win ? 120 : 96} className={`mx-auto ${win ? 'deal-bounce' : 'animate-rise'}`} />
        <p id="deal-title" className="section-label mt-2">{headline}</p>
        <p className="mt-1 text-[15px] text-muted">{action} @ {formatPrice(order.fill_price)}</p>

        <div className="relative my-4">
          <p className={`display relative text-[64px] leading-none tabular-nums ${win ? 'text-gain' : loss ? 'text-loss' : 'text-ink'} ${done ? 'deal-pop' : ''}`}
            aria-live="polite" aria-label={`${pnl >= 0 ? 'Made' : 'Lost'} ${formatMoney(Math.abs(pnl))}`}>
            {shown > 0 ? '+' : shown < 0 ? '-' : ''}{formatMoney(Math.abs(shown))}
          </p>
          {pct != null && (
            <span className={`mt-3 inline-flex items-center gap-1 rounded-full px-3 py-1 text-[14px] font-bold tabular-nums ${win ? 'bg-gain/15 text-gain' : loss ? 'bg-loss/15 text-loss' : 'bg-surface-2 text-muted'} ${done ? 'animate-pop' : 'opacity-0'}`}>
              {win ? <TrendingUp className="size-4" /> : <TrendingDown className="size-4" />}
              {pct > 0 ? '+' : ''}{pct.toFixed(pct !== 0 && Math.abs(pct) < 10 ? 2 : 1)}%
            </span>
          )}
        </div>

        {basis > 0 && (
          <div className="mb-5 flex flex-col gap-2 text-left text-[14px]">
            <Bar label={order.side === 'cover' ? 'Shorted for' : 'You put in'} cents={basis} width={1 / Math.max(ratio, 1)} tone="bg-surface-2" />
            <Bar label={order.side === 'cover' ? 'Bought back for' : 'You got back'} cents={order.fill_cents}
              width={ratio / Math.max(ratio, 1)} tone={win ? 'bg-gain' : loss ? 'bg-loss' : 'bg-accent'} grow />
          </div>
        )}
        <p className="mb-5 text-[14px] text-muted">
          {win ? 'The profit is in your cash, ready for the next one.' : loss ? 'Not every trade wins. Every pro has days like this.' : 'No gain, no loss. Your money is back in cash.'}
        </p>
        <Button className="w-full" onClick={onDone}>{win ? 'Let’s go!' : 'Got it'}</Button>
      </div>
    </dialog>
  );
}

function Bar({ label, cents, width, tone, grow }) {
  return (
    <div>
      <div className="mb-1 flex justify-between"><span className="text-muted">{label}</span><span className="font-semibold tabular-nums">{formatMoney(cents)}</span></div>
      <div className="h-2.5 overflow-hidden rounded-full bg-bg">
        <div className={`h-full rounded-full ${tone} ${grow ? 'deal-bar' : ''}`} style={{ width: `${Math.max(width * 100, 3)}%` }} />
      </div>
    </div>
  );
}

const TOAST_MS = 4500;

/** Advanced mode: a short-lived result overlay with a confetti burst on a win. */
export function DealToast({ order, onDone }) {
  const pnl = order.pnl_cents;
  const basis = order.pnl_basis_cents || 0;
  const win = pnl > 0;
  const loss = pnl < 0;
  const pct = basis > 0 ? (pnl / basis) * 100 : null;
  const [shown] = useCountUp(pnl, 900);
  const [paused, setPaused] = useState(false);
  const doneRef = useRef(onDone);
  useEffect(() => { doneRef.current = onDone; }, [onDone]);

  useEffect(() => {
    if (paused) return undefined;
    const t = setTimeout(() => doneRef.current(), TOAST_MS);
    return () => clearTimeout(t);
  }, [paused]);

  const qty = formatQty(order.fill_quantity);
  const action = order.side === 'cover' ? `Covered ${qty} ${order.symbol}` : `Sold ${qty} ${order.symbol}`;
  return (
    <div className="pointer-events-none fixed inset-x-0 top-6 z-50 flex justify-center px-4">
      {win && (
        <div aria-hidden className="absolute left-1/2 top-10">
          {CONFETTI.map((c, i) => (
            <span key={i} className="deal-confetti absolute"
              style={{ '--dx': c.dx, '--dy': c.dy, '--rot': c.rot, animationDelay: c.delay, width: c.w, height: c.round ? c.w : c.h, background: c.color, borderRadius: c.round ? '999px' : '2px' }} />
          ))}
        </div>
      )}
      <button type="button" role="status" onClick={() => doneRef.current()}
        onMouseEnter={() => setPaused(true)} onMouseLeave={() => setPaused(false)}
        aria-label={`${action}. ${pnl >= 0 ? 'Made' : 'Lost'} ${formatMoney(Math.abs(pnl))}. Dismiss.`}
        className="deal-toast pointer-events-auto relative flex items-center gap-4 overflow-hidden rounded-tile border border-divider bg-surface px-5 py-3.5 text-left shadow-2xl">
        <span className={`grid size-10 shrink-0 place-items-center rounded-full ${win ? 'bg-gain/15 text-gain' : loss ? 'bg-loss/15 text-loss' : 'bg-surface-2 text-muted'}`}>
          {loss ? <TrendingDown className="size-5" /> : <TrendingUp className="size-5" />}
        </span>
        <span className="min-w-0">
          <span className="block text-[13px] text-muted">{action} @ {formatPrice(order.fill_price)}</span>
          <span className="flex items-baseline gap-2">
            <span className={`display text-[28px] tabular-nums ${win ? 'text-gain' : loss ? 'text-loss' : 'text-ink'}`}>
              {shown > 0 ? '+' : shown < 0 ? '-' : ''}{formatMoney(Math.abs(shown))}
            </span>
            {pct != null && (
              <span className={`text-[14px] font-semibold tabular-nums ${win ? 'text-gain' : loss ? 'text-loss' : 'text-muted'}`}>
                {pct > 0 ? '+' : ''}{pct.toFixed(Math.abs(pct) < 10 ? 2 : 1)}%
              </span>
            )}
          </span>
        </span>
        <span aria-hidden className={`deal-toast-timer absolute inset-x-0 bottom-0 h-0.5 origin-left ${win ? 'bg-gain' : loss ? 'bg-loss' : 'bg-accent'}`}
          style={{ animationDuration: `${TOAST_MS}ms`, animationPlayState: paused ? 'paused' : 'running' }} />
      </button>
    </div>
  );
}
