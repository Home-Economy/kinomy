import { useEffect, useState } from 'react';
import { ArrowDownLeft, ArrowUpRight, Check, Lock, Scale, Store, Users } from 'lucide-react';

/* kinomy's public landing page at /. The app itself lives at /app. */

const APP = '/app';
const SIGN_UP = '/app/sign-up';
const SIGN_IN = '/app/sign-in';
const KID_LOGIN = '/app/kid-login';

export default function Landing() {
  return (
    <div className="overflow-x-clip">
      <Nav />
      <main>
        <Hero />
        <Statement />
        <Investing />
        <Parents />
        <Promises />
        <Closing />
      </main>
      <Footer />
    </div>
  );
}

/* ---------- shared bits ---------- */

function Wordmark({ className = '' }) {
  return (
    <a href="/" className={`flex items-center gap-2.5 ${className}`} aria-label="kinomy home">
      <img src="/bo/peeking.webp" width={44} height={30} alt="" draggable={false} />
      <span className="display text-[26px]">kinomy</span>
    </a>
  );
}

function PrimaryLink({ href, children, className = '' }) {
  return (
    <a href={href}
      className={`inline-flex h-12 items-center justify-center rounded-full bg-accent px-6 text-[16px] font-semibold text-white transition hover:bg-accent-hover ${className}`}>
      {children}
    </a>
  );
}

function SecondaryLink({ href, children, className = '' }) {
  return (
    <a href={href}
      className={`inline-flex h-12 items-center justify-center rounded-full bg-surface-2 px-6 text-[16px] font-semibold text-ink transition hover:bg-[#2c3449] ${className}`}>
      {children}
    </a>
  );
}

const usd = (cents) => `$${(Math.abs(cents) / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const signed = (cents) => (cents > 0 ? `+${usd(cents)}` : cents < 0 ? `−${usd(cents)}` : usd(0));

function useReducedMotion() {
  const [reduced] = useState(() => typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  return reduced;
}

/* ---------- nav ---------- */

function Nav() {
  return (
    <header className="relative z-10 mx-auto flex max-w-[1200px] items-center justify-between gap-6 px-5 py-5 sm:px-8">
      <Wordmark />
      <nav className="hidden items-center gap-8 text-[15px] text-muted md:flex" aria-label="Sections">
        <a href="#how" className="transition hover:text-ink">How it works</a>
        <a href="#investing" className="transition hover:text-ink">Investing</a>
        <a href="#parents" className="transition hover:text-ink">For parents</a>
      </nav>
      <div className="flex items-center gap-2">
        <a href={SIGN_IN} className="hidden h-10 items-center rounded-full px-4 text-[15px] font-semibold text-ink transition hover:bg-surface sm:inline-flex">
          Sign in
        </a>
        <a href={APP} className="inline-flex h-10 items-center rounded-full bg-ink px-5 text-[15px] font-semibold text-bg transition hover:bg-white">
          Open kinomy
        </a>
      </div>
    </header>
  );
}

/* ---------- hero ---------- */

function Hero() {
  return (
    <section className="relative">
      <div aria-hidden className="pointer-events-none absolute -top-40 left-[-10%] h-[720px] w-[900px] bg-[radial-gradient(closest-side,rgba(51,102,255,0.22),transparent)]" />
      <div className="relative mx-auto grid max-w-[1200px] items-center gap-14 px-5 pb-20 pt-10 sm:px-8 lg:grid-cols-[1.2fr_1fr] lg:gap-10 lg:pb-28 lg:pt-16">
        <div className="flex flex-col gap-7">
          <h1 className="display text-[54px] sm:text-[76px] lg:text-[76px] xl:text-[84px]" style={{ lineHeight: 0.95 }}>
            Your family&rsquo;s <br className="hidden sm:block" />own economy.
          </h1>
          <p className="max-w-[34rem] text-pretty text-[18px] leading-[1.6] text-muted sm:text-[19px]">
            Parents are the bank. Teens earn from chores and an allowance, pay each other, save for interest,
            and invest at real market prices. The money is pretend. The habits are real.
          </p>
          <div className="flex flex-wrap items-center gap-3">
            <PrimaryLink href={SIGN_UP}>Start a family</PrimaryLink>
            <SecondaryLink href={SIGN_IN}>Sign in</SecondaryLink>
          </div>
          <p className="text-[15px] text-muted">
            Got a sign-in code from a parent? <a href={KID_LOGIN} className="font-semibold text-accent-text hover:underline">Sign in as a kid</a>
          </p>
        </div>
        <HeroWallets />
      </div>
    </section>
  );
}

const FEED = [
  { id: 'chore', icon: Check, title: 'Mowed the lawn', meta: 'Chore approved by $mom', cents: 800 },
  { id: 'pizza', icon: ArrowUpRight, title: 'To $jake', meta: 'Pizza 🍕', cents: -350 },
  { id: 'allow', icon: ArrowDownLeft, title: 'Allowance', meta: 'Every Friday', cents: 1000 },
  { id: 'store', icon: Store, title: 'Family store', meta: 'Movie night pick', cents: -500 },
];

/** A parent's treasury and a teen's wallet, the way they look in the app. A chore payout lands on load. */
function HeroWallets() {
  const reduced = useReducedMotion();
  const [landed, setLanded] = useState(reduced);
  const [balance, setBalance] = useState(reduced ? 14250 : 13450);

  useEffect(() => {
    if (reduced) return undefined;
    let frame;
    const start = setTimeout(() => {
      setLanded(true);
      const from = 13450;
      const to = 14250;
      const t0 = performance.now();
      const tick = (now) => {
        const p = Math.min(1, (now - t0) / 700);
        const eased = 1 - (1 - p) ** 3;
        setBalance(Math.round(from + (to - from) * eased));
        if (p < 1) frame = requestAnimationFrame(tick);
      };
      frame = requestAnimationFrame(tick);
    }, 900);
    return () => { clearTimeout(start); cancelAnimationFrame(frame); };
  }, [reduced]);

  const feed = landed ? FEED : FEED.slice(1);

  return (
    <div className="relative mx-auto w-full max-w-[460px] lg:mr-0 lg:pt-6" aria-label="Example: a parent's treasury and a teen's wallet" role="img">
      {/* Parent: the family treasury. */}
      <div className="absolute -left-1 -top-2 w-[230px] -rotate-[4deg] rounded-tile border border-divider bg-surface p-5 shadow-[0_30px_60px_-20px_rgba(0,0,0,0.6)] sm:-left-16 sm:-top-6">
        <div className="flex items-center justify-between text-[13px] text-muted">
          <span>Family treasury</span>
          <span className="rounded-full bg-caramel/15 px-2 py-0.5 text-[12px] font-semibold text-caramel">Parent</span>
        </div>
        <div className="display mt-1 text-[64px] text-caramel" style={{ lineHeight: 1 }}>∞</div>
        <div className="mt-1 text-[13px] text-muted">Printed this month <span className="font-semibold text-ink">$212.00</span></div>
      </div>

      {/* Teen: the wallet. */}
      <div className="relative ml-auto mt-36 w-full max-w-[380px] rounded-card border border-divider bg-surface p-6 shadow-[0_40px_80px_-30px_rgba(0,0,0,0.75)] sm:mt-20">
        <div className="flex items-center gap-3">
          <span className="grid size-10 place-items-center rounded-full bg-accent text-[16px] font-bold text-white">M</span>
          <div className="flex flex-col">
            <span className="text-[15px] font-semibold">$maya</span>
            <span className="text-[13px] text-muted">Cash</span>
          </div>
        </div>
        <div className="display mt-5 text-[52px]" aria-live="off">{usd(balance)}</div>
        <div className="mt-5 grid grid-cols-2 gap-2">
          <span className="flex h-11 items-center justify-center rounded-full bg-accent text-[15px] font-semibold text-white">Pay</span>
          <span className="flex h-11 items-center justify-center rounded-full bg-surface-2 text-[15px] font-semibold">Request</span>
        </div>
        <ul className="mt-6 flex flex-col">
          {feed.map((row, i) => (
            <li key={row.id}
              className={`flex items-center gap-3 border-t border-divider py-3 ${row.id === 'chore' && !reduced ? 'animate-rise' : ''} ${i === 0 ? 'border-t-0' : ''}`}>
              <span className={`grid size-9 place-items-center rounded-full ${row.cents > 0 ? 'bg-gain/15 text-gain' : 'bg-surface-2 text-muted'}`}>
                <row.icon className="size-4" />
              </span>
              <span className="flex min-w-0 flex-1 flex-col">
                <span className="truncate text-[15px] font-semibold">{row.title}</span>
                <span className="truncate text-[13px] text-muted">{row.meta}</span>
              </span>
              <span className={`text-[15px] font-semibold ${row.cents > 0 ? 'text-gain' : 'text-ink'}`}>{signed(row.cents)}</span>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

/* ---------- how it works: a month on a teen's statement ---------- */

const STATEMENT = [
  {
    group: 'Earned',
    rows: [
      { date: 'Nov 1–29', what: 'Allowance', note: '$10 every Friday, paid automatically', cents: 5000 },
      { date: 'Nov 9', what: 'Mowed the lawn', note: 'Open chore: first to claim it gets it', cents: 800 },
      { date: 'Nov 1–30', what: 'Emptied the dishwasher', note: 'Daily chore, approved with a photo', cents: 1400 },
      { date: 'Nov 30', what: 'Savings interest', note: '4% a year, worked out daily, paid monthly', cents: 41 },
    ],
  },
  {
    group: 'Spent and sent',
    rows: [
      { date: 'Nov 14', what: 'To $jake', note: 'Instant, no approval needed between siblings', cents: -350 },
      { date: 'Nov 21', what: 'Family store', note: 'Paid at the register with a QR code', cents: -500 },
      { date: 'Nov 22', what: 'Request from $dad', note: 'Half of the new headphones, accepted', cents: -2000 },
    ],
  },
  {
    group: 'Saved and invested',
    rows: [
      { date: 'Nov 15', what: 'Moved to Savings', note: 'Earns interest until she moves it back', cents: -2500 },
      { date: 'Nov 24', what: 'Bought BTC', note: 'At the live price, with her own money', cents: -1500 },
    ],
  },
];

function Statement() {
  return (
    <section id="how" className="scroll-mt-8 border-t border-divider">
      <div className="mx-auto grid max-w-[1200px] gap-12 px-5 py-20 sm:px-8 lg:grid-cols-[0.8fr_1.2fr] lg:gap-16 lg:py-28">
        <div className="flex flex-col gap-5 lg:sticky lg:top-10 lg:self-start">
          <h2 className="display text-[40px] sm:text-[52px]">Everything a real account does.</h2>
          <p className="max-w-[30rem] text-[17px] leading-[1.65] text-muted">
            Your teen gets a wallet, a savings account and an investing account. Money comes in from chores and an
            allowance. It goes out to siblings, to the family store, and into savings or the market. Here is one month
            of it.
          </p>
        </div>

        <div className="rounded-card border border-divider bg-surface">
          <div className="flex items-baseline justify-between gap-4 px-6 pb-4 pt-6 sm:px-8">
            <div>
              <div className="text-[17px] font-semibold">$maya&rsquo;s statement</div>
              <div className="text-[14px] text-muted">November 2026</div>
            </div>
            <div className="text-right">
              <div className="text-[14px] text-muted">Closing cash</div>
              <div className="display text-[28px]">$142.50</div>
            </div>
          </div>
          {STATEMENT.map((g) => (
            <div key={g.group}>
              <div className="bg-surface-2/50 px-6 py-2 text-[14px] font-semibold text-muted sm:px-8">{g.group}</div>
              <ul>
                {g.rows.map((r) => (
                  <li key={r.what} className="grid grid-cols-[1fr_auto] gap-x-4 border-t border-divider px-6 py-4 first:border-t-0 sm:grid-cols-[88px_1fr_auto] sm:px-8">
                    <span className="hidden pt-0.5 text-[14px] text-muted sm:block">{r.date}</span>
                    <span className="flex flex-col">
                      <span className="text-[16px] font-semibold">{r.what}</span>
                      <span className="text-[14px] text-muted">{r.note}</span>
                    </span>
                    <span className={`pt-0.5 text-[16px] font-semibold ${r.cents > 0 ? 'text-gain' : 'text-ink'}`}>{signed(r.cents)}</span>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}

/* ---------- investing ---------- */

// A made-up month of a price, drawn like the app's chart.
const PRICES = [61.2, 60.8, 61.5, 62.1, 61.7, 62.6, 63.4, 62.9, 63.8, 64.5, 63.9, 63.1, 63.6, 64.8, 65.9, 65.2,
  66.1, 67.3, 66.8, 66.2, 67.5, 68.4, 67.9, 69.1, 70.2, 69.6, 70.8, 71.9, 71.2, 72.4];

function PriceChart() {
  const w = 560;
  const h = 220;
  const min = Math.min(...PRICES) - 1;
  const max = Math.max(...PRICES) + 1;
  const pts = PRICES.map((p, i) => [(i / (PRICES.length - 1)) * w, h - ((p - min) / (max - min)) * h]);
  const line = pts.map(([x, y], i) => `${i ? 'L' : 'M'}${x.toFixed(1)} ${y.toFixed(1)}`).join(' ');
  const [lx, ly] = pts[pts.length - 1];
  return (
    <svg viewBox={`0 0 ${w} ${h + 8}`} className="h-auto w-full" aria-hidden>
      <defs>
        <linearGradient id="kinomy-area" x1="0" x2="0" y1="0" y2="1">
          <stop offset="0" stopColor="#34d399" stopOpacity="0.22" />
          <stop offset="1" stopColor="#34d399" stopOpacity="0" />
        </linearGradient>
      </defs>
      <line x1="0" x2={w} y1={pts[0][1]} y2={pts[0][1]} stroke="#98a0b3" strokeOpacity="0.35" strokeDasharray="2 5" />
      <path d={`${line} L${w} ${h} L0 ${h} Z`} fill="url(#kinomy-area)" />
      <path d={line} fill="none" stroke="#34d399" strokeWidth="2.5" strokeLinejoin="round" strokeLinecap="round" />
      <circle cx={lx} cy={ly} r="5" fill="#34d399" />
    </svg>
  );
}

const LEADERS = [
  { handle: '$maya', ret: '+6.2%', up: true },
  { handle: '$sam', ret: '+0.4%', up: true },
  { handle: '$jake', ret: '−1.8%', up: false },
];

function Investing() {
  return (
    <section id="investing" className="scroll-mt-8 border-t border-divider">
      <div className="mx-auto flex max-w-[1200px] flex-col gap-12 px-5 py-20 sm:px-8 lg:py-28">
        <div className="grid gap-6 lg:grid-cols-2 lg:items-end lg:gap-16">
          <h2 className="display text-[40px] sm:text-[52px]">Real prices. Pretend money.</h2>
          <p className="max-w-[34rem] text-[17px] leading-[1.65] text-muted">
            Teens buy and sell crypto at live prices, around the clock. Families with stock trading turned on can
            trade US stocks and ETFs too, long or short, with market, limit and stop orders. Losing money here costs
            nothing but pride.
          </p>
        </div>

        <div className="grid gap-4 lg:grid-cols-[1.5fr_1fr]">
          <div className="flex flex-col gap-4 rounded-card border border-divider bg-surface p-6 sm:p-8">
            <div className="flex flex-wrap items-end justify-between gap-4">
              <div>
                <div className="text-[15px] text-muted">$maya&rsquo;s investing</div>
                <div className="display mt-1 text-[44px]">$312.06</div>
                <div className="text-[15px] font-semibold text-gain">+$18.21 (6.2%) this month</div>
              </div>
              <div className="flex gap-1 rounded-full bg-surface-2 p-1 text-[13px] font-semibold text-muted">
                {['1D', '1W', '1M', '1Y'].map((r) => (
                  <span key={r} className={`rounded-full px-3 py-1 ${r === '1M' ? 'bg-bg text-ink' : ''}`}>{r}</span>
                ))}
              </div>
            </div>
            <PriceChart />
          </div>

          <div className="flex flex-col gap-4">
            <div className="rounded-card border border-divider bg-surface p-6">
              <div className="flex items-center justify-between">
                <span className="text-[17px] font-semibold">Buy BTC</span>
                <span className="text-[14px] text-muted">Market order</span>
              </div>
              <dl className="mt-4 flex flex-col gap-2 text-[15px]">
                <div className="flex justify-between"><dt className="text-muted">Amount</dt><dd className="font-semibold">$15.00</dd></div>
                <div className="flex justify-between"><dt className="text-muted">Cash available</dt><dd>$142.50</dd></div>
                <div className="flex justify-between"><dt className="text-muted">Confirm with</dt><dd className="flex items-center gap-1.5"><Lock className="size-3.5" /> PIN</dd></div>
              </dl>
            </div>
            <div className="flex-1 rounded-card border border-divider bg-surface p-6">
              <div className="flex items-center gap-2 text-[17px] font-semibold"><Users className="size-4 text-accent-text" /> Family leaderboard</div>
              <ol className="mt-3 flex flex-col">
                {LEADERS.map((l, i) => (
                  <li key={l.handle} className="flex items-center justify-between border-t border-divider py-2.5 text-[15px] first:border-t-0">
                    <span className="flex items-center gap-3"><span className="w-4 text-muted">{i + 1}</span><span className="font-semibold">{l.handle}</span></span>
                    <span className={`font-semibold ${l.up ? 'text-gain' : 'text-loss'}`}>{l.ret}</span>
                  </li>
                ))}
              </ol>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

/* ---------- parents ---------- */

const CONTROLS = [
  { title: 'Allowance and interest', body: 'Set an allowance for each kid and one savings rate for the family. kinomy pays them on schedule.' },
  { title: 'Chores with a price', body: 'Assign a chore or leave it open for whoever claims it first. Approve it and it pays out. Send it back with a note if it isn’t done.' },
  { title: 'Limits and freezes', body: 'Set a daily sending limit per kid, or freeze a wallet. A PIN guards every payment and trade.' },
  { title: 'Your own store', body: 'Sell screen time, treats or a movie pick. Kids pay at the register with a QR code, a tap card or a request on their phone.' },
];

function Parents() {
  return (
    <section id="parents" className="scroll-mt-8 border-t border-divider">
      <div className="mx-auto grid max-w-[1200px] gap-12 px-5 py-20 sm:px-8 lg:grid-cols-[1fr_1.1fr] lg:gap-20 lg:py-28">
        <div className="flex flex-col gap-6">
          <h2 className="display text-[40px] sm:text-[52px]">You run the central bank.</h2>
          <p className="max-w-[30rem] text-[17px] leading-[1.65] text-muted">
            Parents have unlimited money. Whatever you pay out comes from the family treasury, and whatever kids spend
            at your store goes back into it. You see every transaction in the family.
          </p>
          <div className="mt-2 flex items-end gap-5">
            <span className="display text-[160px] text-caramel sm:text-[200px]" style={{ lineHeight: 0.7 }} aria-hidden>∞</span>
            <span className="pb-2 text-[15px] leading-snug text-muted">A parent&rsquo;s balance,<br />as the app shows it.</span>
          </div>
        </div>
        <dl className="flex flex-col">
          {CONTROLS.map((c) => (
            <div key={c.title} className="flex flex-col gap-1.5 border-t border-divider py-6 first:border-t-0 first:pt-0 lg:first:pt-2">
              <dt className="text-[19px] font-semibold">{c.title}</dt>
              <dd className="max-w-[34rem] text-[16px] leading-[1.6] text-muted">{c.body}</dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}

/* ---------- promises ---------- */

const PROMISES = [
  { icon: Lock, title: 'No real money, ever', body: 'No cards, no bank links, no cash-outs. Nothing in kinomy turns into real money.' },
  { icon: Scale, title: 'Balances that add up', body: 'Every cent moves through a double-entry ledger, so balances can’t drift or be faked from a phone.' },
  { icon: Users, title: 'Made for teens', body: 'Teens don’t need an email to join. No ads, no tracking, and parents can delete a kid’s data.' },
];

function Promises() {
  return (
    <section className="border-t border-divider bg-surface/40">
      <div className="mx-auto grid max-w-[1200px] gap-10 px-5 py-16 sm:px-8 md:grid-cols-3 lg:py-20">
        {PROMISES.map((p) => (
          <div key={p.title} className="flex flex-col gap-3">
            <p.icon className="size-5 text-accent-text" aria-hidden />
            <h3 className="text-[18px] font-semibold">{p.title}</h3>
            <p className="text-[15px] leading-[1.6] text-muted">{p.body}</p>
          </div>
        ))}
      </div>
    </section>
  );
}

/* ---------- closing ---------- */

function Closing() {
  return (
    <section className="border-t border-divider">
      <div className="mx-auto flex max-w-[1200px] flex-col items-start gap-8 px-5 py-20 sm:px-8 md:flex-row md:items-center md:justify-between lg:py-28">
        <div className="flex items-center gap-6">
          <img src="/bo/cheer.webp" width={128} height={128} alt="Bo the bull, kinomy's mascot" draggable={false} className="shrink-0" />
          <div className="flex flex-col gap-2">
            <h2 className="display text-[36px] sm:text-[44px]">Open your family&rsquo;s bank.</h2>
            <p className="text-[17px] text-muted">Make a family, invite your teens, and set the first allowance. It takes a few minutes.</p>
          </div>
        </div>
        <div className="flex shrink-0 flex-wrap gap-3">
          <PrimaryLink href={SIGN_UP}>Start a family</PrimaryLink>
          <SecondaryLink href={KID_LOGIN}>I have a kid code</SecondaryLink>
        </div>
      </div>
    </section>
  );
}

function Footer() {
  return (
    <footer className="border-t border-divider">
      <div className="mx-auto flex max-w-[1200px] flex-col gap-4 px-5 py-8 text-[14px] text-muted sm:flex-row sm:items-center sm:justify-between sm:px-8">
        <span>kinomy. Pretend money only.</span>
        <nav className="flex gap-6" aria-label="Footer">
          <a href={SIGN_IN} className="hover:text-ink">Sign in</a>
          <a href={SIGN_UP} className="hover:text-ink">Start a family</a>
          <a href={KID_LOGIN} className="hover:text-ink">Kid sign-in</a>
        </nav>
      </div>
    </footer>
  );
}
