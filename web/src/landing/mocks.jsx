// Product previews for the public site. They're drawn with the app's own
// tokens and layout, filled with the Park family's example data (data.js).
// Each is one image to assistive tech, described by its label.
import { ArrowDownLeft, ArrowUpRight, BadgeCheck, CalendarDays, Camera, Delete, Landmark, QrCode, ShoppingBag } from 'lucide-react';
import { CASH, CHORES, SAVINGS, SAVINGS_RATE, STORE, WEEK, signed, usd } from './data.js';

export function Preview({ label, className = '', theme = 'night', children }) {
  return (
    <div role="img" aria-label={label} data-theme={theme}
      className={`relative overflow-hidden bg-bg font-sans text-[15px] text-ink select-none ${className}`}>
      <div aria-hidden className="contents">{children}</div>
    </div>
  );
}

/** A phone outline, sized by its parent's width. */
export function Phone({ label, children, className = '', frame = 'bg-navy', theme }) {
  return (
    <div className={`rounded-[44px] p-[9px] shadow-[0_40px_80px_-30px_rgb(16_27_54/0.55)] ${frame} ${className}`}>
      <Preview label={label} theme={theme} className="aspect-[9/19] rounded-[36px]">
        <div className="flex h-7 items-center justify-between px-6 pt-1 text-[11px] font-semibold">
          <span className="money">9:41</span>
          <span className="h-[18px] w-[70px] rounded-full bg-black" />
          <span className="w-[26px]" />
        </div>
        {children}
      </Preview>
    </div>
  );
}

function Avatar({ name, size = 28, color = '#315cec' }) {
  return (
    <span className="grid shrink-0 place-items-center rounded-full font-semibold text-white"
      style={{ width: size, height: size, fontSize: size * 0.42, background: color }}>{name[0]}</span>
  );
}
const COLORS = { Alex: '#315cec', Sam: '#1f8a70', Jamie: '#b8642a' };

function Glyph({ icon: Icon, tone = 'neutral', size = 28 }) {
  const t = { neutral: 'bg-surface-2 text-ink-2', gain: 'bg-gain-soft text-gain', accent: 'bg-accent-soft text-accent-text' }[tone];
  return <span className={`grid shrink-0 place-items-center rounded-full ${t}`} style={{ width: size, height: size }}><Icon style={{ width: size * 0.46, height: size * 0.46 }} /></span>;
}

const WEEK_ICON = { allowance: CalendarDays, chore: BadgeCheck, savings: Landmark, store: ShoppingBag };

/** Sam's wallet: the teen home screen. */
export function WalletScreen({ highlight }) {
  const rows = [...WEEK].reverse();
  return (
    <div className="flex flex-col gap-3.5 px-4 pt-3 pb-4">
      <div className="flex items-center justify-between">
        <span className="text-[11px] font-semibold text-muted">Park family · $sam</span>
        <span className="size-6 rounded-md bg-surface-2" />
      </div>
      <div>
        <p className="text-[11px] font-semibold text-ink-2">Cash</p>
        <p className="money-display text-[40px]">{usd(CASH)}</p>
        <p className="text-[11px] text-muted"><span className="money font-semibold text-gain">{signed(CASH)}</span> this week</p>
      </div>
      <div className="grid grid-cols-[1fr_1fr_auto] gap-1.5 text-[12px] font-semibold">
        <span className="flex h-9 items-center justify-center gap-1 rounded-[9px] bg-accent text-white"><ArrowUpRight className="size-3.5" />Pay</span>
        <span className="flex h-9 items-center justify-center gap-1 rounded-[9px] border border-line bg-surface-2"><ArrowDownLeft className="size-3.5" />Request</span>
        <span className="grid h-9 w-9 place-items-center rounded-[9px] border border-line bg-surface-2"><QrCode className="size-3.5" /></span>
      </div>
      <div className="grid grid-cols-2 divide-x divide-line rounded-[11px] border border-line bg-surface text-[11px]">
        <div className="p-2.5"><p className="font-semibold text-ink-2">Savings</p><p className="money text-[15px] font-semibold">{usd(SAVINGS)}</p><p className="text-muted">Earns {SAVINGS_RATE}</p></div>
        <div className="p-2.5"><p className="font-semibold text-ink-2">Investing</p><p className="money text-[15px] font-semibold">$0.00</p><p className="text-muted">Not started</p></div>
      </div>
      <div>
        <p className="mb-1 text-[11px] font-semibold text-muted">This week</p>
        <ul className="divide-y divide-line border-t border-line">
          {rows.map((r) => (
            <li key={r.id} className={`flex items-center gap-2.5 py-2 transition-colors duration-300 ${highlight === r.id ? 'bg-accent-soft -mx-2 rounded-md px-2' : ''}`}>
              {r.id === 'send' ? <Avatar name="Jamie" color={COLORS.Jamie} /> : <Glyph icon={WEEK_ICON[r.id]} tone={r.cents > 0 ? 'gain' : 'neutral'} />}
              <span className="min-w-0 flex-1 leading-tight">
                <span className="block truncate text-[12.5px] font-semibold">{r.title}</span>
                <span className="block truncate text-[11px] text-muted">{r.who}</span>
              </span>
              <span className={`money text-[12.5px] font-semibold ${r.cents > 0 ? 'text-gain' : r.id === 'savings' ? 'text-ink-2' : ''}`}>
                {r.id === 'savings' ? usd(-r.cents) : signed(r.cents)}
              </span>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

/** A parent's chore list with two waiting for review. */
export function ChoresPanel({ compact = false }) {
  return (
    <div className="flex flex-col gap-2 p-4 text-[13px]">
      <div className="flex items-center justify-between">
        <p className="title text-[17px]">Chores</p>
        <span className="rounded-[8px] bg-accent px-2.5 py-1 text-[11.5px] font-semibold text-white">+ New chore</span>
      </div>
      <p className="mt-1 text-[11px] font-semibold text-muted">To review · 2</p>
      <ul className="divide-y divide-line rounded-[11px] border border-line bg-surface px-3">
        {CHORES.slice(0, compact ? 3 : 4).map((c) => (
          <li key={c.title} className="flex items-center gap-2.5 py-2.5">
            <Avatar name={c.who === 'Anyone' ? '?' : c.who} size={26} color={COLORS[c.who] ?? '#646b7c'} />
            <span className="min-w-0 flex-1 leading-tight">
              <span className="flex items-center gap-1.5 truncate font-semibold">{c.title}{c.status === 'review' && <Camera className="size-3 text-muted" />}</span>
              <span className="block truncate text-[11px] text-muted"><span className="money">{usd(c.cents)}</span> · {c.who}{c.repeat ? ` · ${c.repeat}` : ''}</span>
            </span>
            {c.status === 'review'
              ? <span className="rounded-[8px] bg-accent px-2.5 py-1 text-[11.5px] font-semibold text-white">Review</span>
              : <span className="flex items-center gap-1 text-[11px] font-semibold text-muted"><span className="size-1.5 rounded-full bg-muted" />Open</span>}
          </li>
        ))}
      </ul>
    </div>
  );
}

/** The PIN sheet a parent sees when approving a chore. */
export function ApproveSheet() {
  return (
    <div className="flex flex-col items-center gap-3 p-5 text-center">
      <p className="title text-[17px]">Approve and pay</p>
      <p className="text-[12px] text-muted">Pay Sam <span className="money font-semibold text-ink">$10.00</span> for Wash the car</p>
      <div className="flex gap-2.5 py-1">{[1, 1, 1, 0].map((f, i) => <span key={i} className={`size-2.5 rounded-full ${f ? 'bg-accent-text' : 'bg-surface-3'}`} />)}</div>
      <div className="grid grid-cols-3 gap-1.5">
        {['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', 'del'].map((k, i) => k === '' ? <span key={i} /> : (
          <span key={i} className="grid h-9 w-12 place-items-center rounded-[10px] bg-surface-2 text-[15px] font-semibold">
            {k === 'del' ? <Delete className="size-4" /> : k}
          </span>
        ))}
      </div>
    </div>
  );
}

/** The family store as a teen sees it. */
export function StoreGrid() {
  return (
    <div className="flex flex-col gap-2.5 p-4">
      <div className="flex items-center justify-between">
        <p className="title text-[17px]">Park family store</p>
        <span className="text-[11px] text-muted">You have <span className="money font-semibold text-ink">{usd(1750)}</span></span>
      </div>
      <div className="grid grid-cols-2 gap-2">
        {STORE.map((s) => (
          <div key={s.name} className="flex flex-col gap-1.5 rounded-[11px] border border-line bg-surface p-2.5">
            <span className="grid aspect-[4/3] place-items-center rounded-[8px] bg-surface-2 text-[28px]">{s.emoji}</span>
            <span className="truncate text-[11.5px] font-semibold leading-tight">{s.name}</span>
            <span className="flex items-center justify-between text-[11px]">
              <span className="money font-semibold">{usd(s.cents)}</span>
              {s.left && <span className="text-muted">{s.left} left</span>}
            </span>
          </div>
        ))}
      </div>
    </div>
  );
}

/** The register's pay code, shown on a teen's phone. */
export function PayCode() {
  // A fixed, decorative QR-like pattern; not a real code.
  const cells = Array.from({ length: 21 * 21 }, (_, i) => {
    const x = i % 21; const y = Math.floor(i / 21);
    const finder = (a, b) => a >= 0 && a < 7 && b >= 0 && b < 7 && (a === 0 || a === 6 || b === 0 || b === 6 || (a > 1 && a < 5 && b > 1 && b < 5));
    if (finder(x, y) || finder(x - 14, y) || finder(x, y - 14)) return 1;
    if ((x < 8 && y < 8) || (x > 12 && y < 8) || (x < 8 && y > 12)) return 0;
    return ((x * 7 + y * 13 + x * y) % 5) < 2 ? 1 : 0;
  });
  return (
    <div className="flex flex-col items-center gap-3 p-5 text-center">
      <p className="title text-[17px]">Pay at the store</p>
      <div className="grid grid-cols-[repeat(21,1fr)] gap-0 rounded-[12px] bg-white p-3" style={{ width: 150 }}>
        {cells.map((c, i) => <span key={i} className={`aspect-square ${c ? 'bg-navy' : ''}`} />)}
      </div>
      <p className="text-[11.5px] text-muted">Show this to a parent at the register.<br />Works once, for 60 seconds.</p>
    </div>
  );
}

/** The savings sheet. */
export function SavingsSheet() {
  return (
    <div className="flex flex-col gap-3 p-4">
      <p className="title text-[17px]">Savings</p>
      <div className="rounded-[11px] border border-line bg-surface p-3.5">
        <p className="text-[11px] font-semibold text-ink-2">In savings</p>
        <p className="money-display text-[32px]">{usd(SAVINGS)}</p>
        <p className="mt-1 text-[11px] text-muted">Earns {SAVINGS_RATE} a year. Worked out daily, paid on the 1st.</p>
      </div>
      <div className="grid grid-cols-2 rounded-[9px] border border-line bg-surface-2 p-0.5 text-[11.5px] font-semibold">
        <span className="rounded-[7px] bg-surface py-1.5 text-center ring-1 ring-line-strong">Cash → Savings</span>
        <span className="py-1.5 text-center text-muted">Savings → Cash</span>
      </div>
      <div className="rounded-[9px] border border-control bg-bg px-3 py-2"><span className="money-display text-[22px]"><span className="text-muted">$</span>5.00</span></div>
      <span className="flex h-9 items-center justify-center rounded-[9px] bg-accent text-[12.5px] font-semibold text-white">Save $5.00</span>
    </div>
  );
}

/** Sending money to a sibling. */
export function PaySheet() {
  return (
    <div className="flex flex-col gap-3 p-4">
      <p className="title text-[17px]">Pay</p>
      <div>
        <p className="mb-1.5 text-[11px] font-semibold text-ink-2">To</p>
        <div className="flex gap-1.5">
          <span className="flex items-center gap-1.5 rounded-[9px] bg-accent py-1 pr-2.5 pl-1 text-[12px] font-semibold text-white"><Avatar name="Jamie" size={22} color={COLORS.Jamie} />Jamie</span>
          <span className="flex items-center gap-1.5 rounded-[9px] border border-line bg-surface-2 py-1 pr-2.5 pl-1 text-[12px] font-semibold"><Avatar name="Alex" size={22} color={COLORS.Alex} />Alex</span>
        </div>
      </div>
      <div>
        <p className="mb-1.5 text-[11px] font-semibold text-ink-2">Amount</p>
        <div className="rounded-[9px] border border-accent-text bg-bg px-3 py-2 ring-3 ring-accent-soft"><span className="money-display text-[26px]"><span className="text-muted">$</span>3.00</span></div>
        <p className="mt-1 text-[11px] text-muted">You have {usd(1750)}</p>
      </div>
      <div>
        <p className="mb-1.5 text-[11px] font-semibold text-ink-2">Note</p>
        <div className="rounded-[9px] border border-control bg-bg px-3 py-2 text-[12.5px]">Movie ticket 🎬</div>
      </div>
      <span className="flex h-9 items-center justify-center rounded-[9px] bg-accent text-[12.5px] font-semibold text-white">Pay $3.00</span>
    </div>
  );
}

/** A receipt: the confirmation after a payment, with a torn edge. */
export function Receipt({ title, lines, total, foot, className = '' }) {
  return (
    <div className={`receipt-edge bg-surface px-5 pt-5 pb-7 text-ink ${className}`}>
      <p className="text-center text-[11px] font-semibold tracking-[0.08em] text-muted uppercase">{title}</p>
      <ul className="mt-3 flex flex-col gap-1.5 text-[13px]">
        {lines.map(([k, v]) => (
          <li key={k} className="flex items-baseline"><span className="text-ink-2">{k}</span><span className="leader" /><span className="money font-semibold">{v}</span></li>
        ))}
      </ul>
      {total && (
        <p className="mt-3 flex items-baseline border-t border-dashed border-line-strong pt-3 text-[15px] font-semibold">
          <span>{total[0]}</span><span className="leader" /><span className="money">{total[1]}</span>
        </p>
      )}
      {foot && <p className="mt-3 text-center text-[11px] text-muted">{foot}</p>}
    </div>
  );
}

/**
 * An illustration of the trading desk: a candle chart shape, a position and
 * an order ticket. Not real prices; the axis carries no numbers on purpose.
 */
export function DeskPreview() {
  // A deterministic walk, so the shape never changes between renders.
  const candles = [];
  let p = 50;
  for (let i = 0; i < 46; i++) {
    const drift = Math.sin(i / 5) * 2.2 + Math.cos(i / 2.3) * 1.4 + 0.35;
    const o = p; const c = p + drift;
    candles.push({ o, c, h: Math.max(o, c) + 1.2 + ((i * 7) % 3) * 0.5, l: Math.min(o, c) - 1 - ((i * 5) % 3) * 0.4 });
    p = c;
  }
  const max = Math.max(...candles.map((k) => k.h)); const min = Math.min(...candles.map((k) => k.l));
  const y = (v) => 8 + ((max - v) / (max - min)) * 184;
  return (
    <div className="grid gap-3 p-3 text-[12px] md:grid-cols-[minmax(0,1fr)_200px]">
      <div className="flex flex-col rounded-[12px] border border-line bg-surface">
        <div className="flex items-center gap-3 border-b border-line px-3.5 py-2.5">
          <span className="text-[13px] font-semibold whitespace-nowrap">Example stock</span>
          <span className="hidden text-muted whitespace-nowrap sm:inline">Illustration</span>
          <span className="ml-auto flex gap-1 text-[11px] font-semibold text-muted">
            {['1D', '1W', '1M', '1Y'].map((r) => <span key={r} className={`rounded-[6px] px-1.5 py-0.5 ${r === '1M' ? 'bg-surface-3 text-ink' : ''}`}>{r}</span>)}
          </span>
        </div>
        <svg viewBox="0 0 460 200" className="h-auto w-full" preserveAspectRatio="none">
          {[40, 80, 120, 160].map((g) => <line key={g} x1="0" x2="460" y1={g} y2={g} stroke="var(--k-chart-grid)" strokeWidth="1" />)}
          {candles.map((k, i) => {
            const x = 8 + i * 9.8; const up = k.c >= k.o;
            const color = up ? 'var(--k-gain)' : 'var(--k-loss)';
            return (
              <g key={i}>
                <line x1={x + 3} x2={x + 3} y1={y(k.h)} y2={y(k.l)} stroke={color} strokeWidth="1" />
                <rect x={x} y={y(Math.max(k.o, k.c))} width="6" height={Math.max(1.5, Math.abs(y(k.o) - y(k.c)))} fill={color} rx="1" />
              </g>
            );
          })}
        </svg>
        <div className="grid grid-cols-3 border-t border-line text-[11px]">
          {[['Your position', 'None yet'], ['Prices', 'From the market'], ['Money', 'Simulated']].map(([k, v]) => (
            <div key={k} className="border-r border-line px-3.5 py-2 last:border-r-0"><p className="text-muted">{k}</p><p className="text-[12.5px] font-semibold">{v}</p></div>
          ))}
        </div>
      </div>
      <div className="flex flex-col gap-2.5 rounded-[12px] border border-line bg-surface p-3.5">
        <div className="grid grid-cols-2 rounded-[8px] border border-line bg-surface-2 p-0.5 text-[11.5px] font-semibold">
          <span className="rounded-[6px] bg-surface py-1 text-center ring-1 ring-line-strong">Buy</span>
          <span className="py-1 text-center text-muted">Sell</span>
        </div>
        {[['Order', 'Market'], ['Amount', '$5.00'], ['Buying power', '$14.50']].map(([k, v]) => (
          <p key={k} className="flex items-baseline text-[12px]"><span className="text-muted">{k}</span><span className="leader" /><span className="money font-semibold">{v}</span></p>
        ))}
        <p className="text-[11px] leading-snug text-muted">Market, limit and stop orders. Every order needs your PIN.</p>
        <span className="mt-auto flex h-9 items-center justify-center rounded-[9px] bg-accent text-[12.5px] font-semibold text-white">Review order</span>
      </div>
    </div>
  );
}

/** The per-kid controls a parent sees. */
export function ControlsPanel() {
  const rows = [
    ['Allowance', '$15.00 every Friday'],
    ['Daily sending limit', '$20.00'],
    ['Wallet', 'Active'],
    ['Investing cap', '50% of their money'],
  ];
  const toggles = [['Trading', true], ['Shorting', false]];
  return (
    <div className="flex flex-col gap-3 p-4 text-[12.5px]">
      <div className="flex items-center gap-2.5">
        <Avatar name="Sam" size={34} color={COLORS.Sam} />
        <span><span className="block text-[14px] font-semibold">Sam</span><span className="text-[11px] text-muted">$sam · <span className="money">{usd(CASH)}</span> cash · <span className="money">{usd(SAVINGS)}</span> saved</span></span>
      </div>
      <ul className="divide-y divide-line rounded-[11px] border border-line bg-surface px-3.5">
        {rows.map(([k, v]) => <li key={k} className="flex items-center justify-between gap-3 py-2.5"><span className="text-ink-2">{k}</span><span className="font-semibold">{v}</span></li>)}
        {toggles.map(([k, on]) => (
          <li key={k} className="flex items-center justify-between py-2.5">
            <span className="text-ink-2">{k}</span>
            <span className={`relative h-5 w-8 rounded-full ${on ? 'bg-accent' : 'border border-control bg-surface-2'}`}>
              <span className={`absolute top-[2px] size-4 rounded-full bg-white ${on ? 'left-[14px]' : 'left-[2px]'}`} />
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}

/** A parent's home: what needs attention, and the kids. */
export function ParentScreen() {
  return (
    <div className="flex flex-col gap-3.5 px-4 pt-3 pb-4 text-[12.5px]">
      <span className="text-[11px] font-semibold text-muted">Park family · $alex</span>
      <p className="title text-[20px] leading-tight">The Park family bank</p>
      <div>
        <p className="mb-1.5 text-[11px] font-semibold text-muted">Needs you</p>
        <div className="flex flex-col gap-1.5">
          {[['2 chores to review', 'Approve to pay'], ['1 store order to hand over', 'Already paid']].map(([a, b]) => (
            <div key={a} className="rounded-[10px] border border-line bg-surface px-3 py-2"><p className="font-semibold">{a}</p><p className="text-[11px] text-muted">{b}</p></div>
          ))}
        </div>
      </div>
      <div className="grid grid-cols-2 gap-1.5 text-[12px] font-semibold">
        <span className="flex h-9 items-center justify-center rounded-[9px] bg-accent text-white">Send</span>
        <span className="flex h-9 items-center justify-center rounded-[9px] border border-line bg-surface-2">Charge</span>
      </div>
      <div>
        <p className="mb-1.5 text-[11px] font-semibold text-muted">Kids</p>
        <ul className="divide-y divide-line rounded-[11px] border border-line bg-surface">
          {[['Jamie', 3300, 0], ['Sam', CASH, SAVINGS]].map(([n, c, s]) => (
            <li key={n} className="flex items-center gap-2.5 px-3 py-2.5">
              <Avatar name={n} size={26} color={COLORS[n]} />
              <span className="flex-1"><span className="block font-semibold">{n}</span><span className="text-[11px] text-muted">$15.00 every Friday</span></span>
              <span className="text-right"><span className="money block font-semibold">{usd(c)}</span><span className="money text-[11px] text-muted">{usd(s)} saved</span></span>
            </li>
          ))}
        </ul>
      </div>
      <div>
        <p className="mb-1 text-[11px] font-semibold text-muted">Family activity</p>
        <ul className="divide-y divide-line border-t border-line">
          {[['Sam → Jamie', 'Movie ticket', '$3.00'], ['Sam at the store', 'Snack from the pantry', '+$2.50']].map(([a, b, c]) => (
            <li key={a} className="flex items-center justify-between py-2">
              <span><span className="block font-semibold">{a}</span><span className="text-[11px] text-muted">{b}</span></span>
              <span className={`money font-semibold ${c.startsWith('+') ? 'text-gain' : 'text-ink-2'}`}>{c}</span>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

