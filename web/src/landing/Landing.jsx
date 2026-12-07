import { useEffect, useRef, useState } from 'react';
import { ArrowRight, Check, Globe, Heart, Menu, Plus, Smartphone, X } from 'lucide-react';
import { CASH, CHORES, FAQ, LINKS, SAVINGS, SAVINGS_RATE, WEEK, signed, usd } from './data.js';
import { BentoShot, PhoneShot } from './Screens.jsx';

/* kinomy's public site at /. The app itself lives at /app. */

export default function Landing() {
  return (
    <div className="overflow-x-clip">
      <a href="#top" className="sr-only z-50 rounded-full bg-ink px-4 py-2 text-white focus:not-sr-only focus:fixed focus:top-3 focus:left-3">Skip to content</a>
      <Nav />
      <main id="top">
        <Hero />
        <Bento />
        <MoreChips />
        <NoRealMoney />
        <OpenSource />
        <SamsWeek />
        <ForParents />
        <Faq />
      </main>
      <Footer />
    </div>
  );
}

/* ---------- shared ---------- */

function Bo({ pose, size, className = '', eager = false }) {
  const height = pose === 'peeking' ? Math.round((size * 345) / 512) : size;
  return <img src={`/bo/${pose}.webp`} width={size} height={height} alt="" draggable={false} loading={eager ? 'eager' : 'lazy'} decoding="async" className={`select-none ${className}`} />;
}

function Wordmark({ className = '' }) {
  return (
    <a href="/" className={`flex items-center gap-1.5 ${className}`} aria-label="kinomy home">
      <Bo pose="peeking" size={42} eager />
      <span className="text-[30px] font-extrabold tracking-[-0.055em] text-ink">kinomy</span>
    </a>
  );
}

function Container({ className = '', children }) {
  return <div className={`mx-auto w-full max-w-[1320px] px-5 sm:px-8 ${className}`}>{children}</div>;
}

const pill = {
  dark: 'inline-flex h-14 min-w-[180px] items-center justify-center gap-2 rounded-full bg-gradient-to-b from-[#26304d] to-navy px-8 text-[18px] font-bold text-white transition-transform duration-200 hover:scale-[1.03] active:scale-[0.98] sm:h-[68px] sm:min-w-[204px] sm:text-[21px]',
  light: 'inline-flex h-14 min-w-[180px] items-center justify-center gap-2 rounded-full bg-surface-2 px-8 text-[18px] font-bold text-ink transition-[transform,background-color] duration-200 hover:scale-[1.03] hover:bg-surface-3 active:scale-[0.98] sm:h-[68px] sm:min-w-[204px] sm:text-[21px]',
};

function GitHubMark({ className = '' }) {
  return (
    <svg viewBox="0 0 16 16" aria-hidden className={className} fill="currentColor">
      <path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z" />
    </svg>
  );
}

/* Hand-drawn yellow marks that sit around headings and cards. */
function Sparks({ className = '' }) {
  return (
    <svg viewBox="0 0 64 64" aria-hidden className={`text-gold ${className}`} fill="none" stroke="currentColor" strokeWidth="7" strokeLinecap="round">
      <path d="M12 8l6 17" /><path d="M40 5l-5 17" /><path d="M56 36l-15-2" />
    </svg>
  );
}
function Swoosh({ className = '' }) {
  return (
    <svg viewBox="0 0 120 160" aria-hidden className={`text-gold ${className}`} fill="none" stroke="currentColor" strokeWidth="11" strokeLinecap="round">
      <path d="M8 12c52-4 98 22 100 84" /><path d="M106 124v14" />
    </svg>
  );
}

/* ---------- nav ---------- */

const NAV = [
  ['#features', 'Features'],
  ['#week', 'How it works'],
  ['#parents', 'For parents'],
  ['#faq', 'FAQ'],
];

function Nav() {
  const [open, setOpen] = useState(false);
  const [scrolled, setScrolled] = useState(false);
  const panel = useRef(null);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 12);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    if (!open) return undefined;
    panel.current?.querySelector('a')?.focus();
    const onKey = (e) => { if (e.key === 'Escape') setOpen(false); };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [open]);

  const solid = scrolled || open;
  return (
    <header className="sticky top-0 z-40 px-3 pt-3 sm:px-6 sm:pt-6">
      <div className={`mx-auto flex h-[68px] max-w-[1320px] items-center justify-between gap-6 rounded-full pr-2 pl-4 transition-[background-color,box-shadow] duration-300 sm:h-[76px] sm:pl-7 ${solid ? 'bg-white shadow-[0_10px_30px_-18px_rgb(0_0_0/0.25)]' : 'bg-transparent'}`}>
        <Wordmark />
        <nav aria-label="Sections" className="hidden items-center gap-7 text-[17px] font-medium lg:flex">
          {NAV.map(([href, label]) => <a key={href} href={href} className="transition-opacity hover:opacity-60">{label}</a>)}
          <a href={LINKS.signIn} className="transition-opacity hover:opacity-60">Sign in</a>
        </nav>
        <div className="flex items-center gap-2 sm:gap-5">
          <a href={LINKS.github} className="hidden items-center gap-2 text-[17px] font-semibold transition-opacity hover:opacity-60 sm:flex">
            <GitHubMark className="size-6" />Source
          </a>
          <a href={LINKS.signUp} className="hidden h-[52px] items-center rounded-full bg-ink px-7 text-[17px] font-bold text-white transition-transform hover:scale-[1.03] sm:inline-flex sm:h-[60px] sm:px-14">Get started</a>
          <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-controls="mobile-menu"
            aria-label={open ? 'Close menu' : 'Open menu'}
            className="grid size-[52px] place-items-center rounded-full bg-surface-2 text-ink lg:hidden">
            {open ? <X className="size-6" /> : <Menu className="size-6" />}
          </button>
        </div>
      </div>
      {open && (
        <div id="mobile-menu" ref={panel} className="animate-pop mx-auto mt-2 max-w-[1320px] rounded-[32px] bg-white p-4 shadow-[0_20px_40px_-20px_rgb(0_0_0/0.3)] lg:hidden">
          <nav aria-label="Sections" className="flex flex-col">
            {[...NAV, [LINKS.signIn, 'Sign in'], [LINKS.github, 'Source code']].map(([href, label]) => (
              <a key={href} href={href} onClick={() => setOpen(false)}
                className="flex items-center justify-between rounded-[20px] px-4 py-3.5 text-[22px] font-bold hover:bg-bg">
                {label}<ArrowRight className="size-5 opacity-40" />
              </a>
            ))}
          </nav>
          <div className="mt-3 grid gap-2">
            <a href={LINKS.signUp} className={pill.dark}>Create your family</a>
            <a href={LINKS.kidLogin} className="py-3 text-center text-[17px] font-bold text-accent-text">I have a code from a parent</a>
          </div>
        </div>
      )}
    </header>
  );
}

/* ---------- hero ---------- */

const FAN = [
  {
    key: 'wallet',
    src: '/screens/wallet.webp',
    width: 780,
    height: 1480,
    rot: '-rotate-[6deg] translate-y-6 z-10',
    chip: '+$15 allowance',
    chipRot: '-rotate-3',
    hide: '',
    priority: 'high',
    label: "Sam's wallet in kinomy, showing $14.50 in cash, $5.00 in savings, investing, and Pay and Request buttons.",
  },
  {
    key: 'chores',
    src: '/screens/chores.webp',
    width: 860,
    height: 1632,
    rot: '-rotate-[1.5deg] z-20',
    chip: 'chores pay',
    chipRot: 'rotate-2',
    hide: '',
    priority: 'high',
    label: "The Park family's chores screen, with Mow the front lawn ready to review and Walk Biscuit coming up.",
  },
  {
    key: 'store',
    src: '/screens/store.webp',
    width: 860,
    height: 1632,
    rot: 'rotate-[2deg] -translate-y-1 z-20',
    chip: 'family store',
    chipRot: '-rotate-2',
    hide: 'hidden md:block',
    label: "The Park family's store, with snacks, extra screen time, picking Friday dinner, and skipping a chore.",
  },
  {
    key: 'savings',
    src: '/screens/savings.webp',
    width: 780,
    height: 1480,
    rot: 'rotate-[6deg] translate-y-7 z-10',
    chip: `${SAVINGS_RATE} interest`,
    chipRot: 'rotate-3',
    hide: 'hidden md:block',
    label: "Sam's savings sheet, showing $5.00 in savings earning 4.00% a year and moving $5.00 from cash.",
  },
];

function Hero() {
  return (
    <section aria-labelledby="hero-title" className="pt-14 text-center sm:pt-20 lg:pt-24">
      <Container className="flex flex-col items-center">
        <h1 id="hero-title" className="headline text-[clamp(52px,7.6vw,100px)]">
          <span className="block text-accent-text">A tiny economy</span>
          <span className="block">for your family</span>
        </h1>
        <p className="mt-6 text-[clamp(19px,2vw,26px)] font-medium text-muted">Earn. Save. Spend. Invest. All with simulated money.</p>
        <div className="mt-9 flex flex-wrap items-center justify-center gap-4 sm:gap-8">
          <a href={LINKS.signUp} className={pill.dark}>Create your family</a>
          <a href={LINKS.signIn} className={pill.light}>Sign in</a>
        </div>
        <a href={LINKS.kidLogin} className="mt-5 text-[16px] font-semibold text-muted underline-offset-4 hover:underline">I&rsquo;m a teen with a code</a>
      </Container>

      <div className="relative mx-auto mt-16 flex max-w-[1320px] items-start justify-center px-4 pb-14 sm:mt-20">
        <Bo pose="waving" size={148} eager className="absolute top-[-104px] left-[2%] z-30 hidden w-[118px] xl:block xl:w-[148px]" />
        {FAN.map((f) => (
          <figure key={f.key} className={`relative -mx-2 w-[198px] shrink-0 transition-transform duration-300 ease-out hover:z-30 hover:-translate-y-2 sm:-mx-1 sm:w-[232px] md:w-[196px] lg:mx-0.5 lg:w-[258px] xl:w-[272px] ${f.rot} ${f.hide}`}>
            <PhoneShot
              src={f.src}
              width={f.width}
              height={f.height}
              alt={f.label}
              eager
              priority={f.priority}
              screenClass="aspect-[390/740]"
            />
            <figcaption className={`absolute -bottom-4 left-1/2 flex -translate-x-1/2 items-center gap-1.5 rounded-full bg-accent py-1.5 pr-4 pl-3 text-[15px] font-bold whitespace-nowrap text-white shadow-[0_8px_20px_-6px_rgb(49_92_236/0.65)] ring-[3px] ring-bg sm:text-[16px] ${f.chipRot}`}>
              <Heart aria-hidden className="size-4 fill-current" />{f.chip}
            </figcaption>
          </figure>
        ))}
      </div>
      <p className="mt-6 text-[14px] text-muted">The Park family&rsquo;s example accounts. Names and numbers are made up.</p>
    </section>
  );
}

/* ---------- bento ---------- */

const BENTO = [
  {
    title: 'Chores that pay',
    sub: 'Post a chore, set a price, approve it with your PIN',
    span: 'lg:col-span-5',
    max: 'max-w-[440px]',
    height: 'h-[320px] lg:h-[360px]',
    src: '/screens/bento-chores.webp',
    width: 1080,
    heightPx: 1000,
    label: 'The Chores screen showing Mow the front lawn ready for a parent to review and Walk Biscuit coming up.',
  },
  {
    title: 'Real prices, pretend money',
    sub: 'Buy and sell at live market prices with kinomy dollars',
    span: 'lg:col-span-7',
    max: 'max-w-[680px]',
    height: 'h-[320px] lg:h-[360px]',
    src: '/screens/bento-desk.webp',
    width: 2120,
    heightPx: 1236,
    label: 'The kinomy investing desk with a live Bitcoin candlestick chart, watchlist, and $5.00 simulated buy order.',
  },
  {
    title: 'A family store',
    sub: 'Snacks, screen time, picking Friday dinner',
    span: 'lg:col-span-7',
    max: 'max-w-[680px]',
    height: 'aspect-[1800/840]',
    src: '/screens/bento-store.webp',
    width: 1800,
    heightPx: 840,
    label: "The Park family's store showing snacks, extra screen time, picking Friday dinner, and skipping a chore.",
  },
  {
    title: 'Savings that grow',
    sub: 'Interest at the rate you pick, paid on the 1st',
    span: 'lg:col-span-5',
    max: 'max-w-[330px]',
    height: 'h-[370px] lg:h-[420px]',
    surface: 'bg-[#161a26]',
    src: '/screens/bento-savings.webp',
    width: 780,
    heightPx: 1026,
    label: 'The Savings sheet showing $5.00 earning 4.00% a year and moving $5.00 from cash to savings.',
  },
  {
    title: 'Pay each other',
    sub: 'Siblings send and request money, with a note',
    span: 'lg:col-span-5',
    max: 'max-w-[375px]',
    height: 'h-[370px] lg:h-[405px]',
    surface: 'bg-[#161a26]',
    src: '/screens/bento-pay.webp',
    width: 920,
    heightPx: 1004,
    label: 'The Pay sheet with Sam sending Jamie $3.00 with the note Movie ticket.',
  },
  {
    title: 'You’re the bank',
    sub: 'Allowances, limits and investing caps, kid by kid',
    span: 'lg:col-span-7',
    max: 'max-w-[520px]',
    height: 'h-[370px] lg:h-[405px]',
    surface: 'bg-[#161a26]',
    src: '/screens/bento-controls.webp',
    width: 1200,
    heightPx: 1080,
    label: "Parent controls for Sam, showing a $15.00 Friday allowance, wallet freeze toggle, and $20 daily sending limit.",
  },
];

function Bento() {
  return (
    <section id="features" aria-label="Features" className="mt-24 scroll-mt-28 sm:mt-32">
      <Container className="grid gap-6 lg:grid-cols-12 lg:gap-8">
        {BENTO.map((b) => (
          <article key={b.title} className={`flex flex-col overflow-hidden rounded-[40px] bg-white px-5 pt-9 text-center sm:px-8 lg:rounded-[51px] lg:pt-11 ${b.span}`}>
            <h2 className="headline text-[30px] tracking-[-0.035em] lg:text-[38px]">{b.title}</h2>
            <p className="mt-2.5 text-[16px] text-muted lg:text-[17px]">{b.sub}</p>
            <div className="mt-8 flex flex-1 items-end justify-center lg:mt-10">
              <BentoShot
                src={b.src}
                width={b.width}
                height={b.heightPx}
                alt={b.label}
                surface={b.surface}
                className={`w-full ${b.height} ${b.max}`}
              />
            </div>
          </article>
        ))}
      </Container>
    </section>
  );
}

const MORE = ['Weekly allowance', 'Chore photos', 'QR pay codes', 'A register on any tablet', 'Daily sending limits', 'Wallet freeze', 'Sign-in codes for teens', 'Limit and stop orders'];

function MoreChips() {
  return (
    <section aria-label="More features" className="mt-24 sm:mt-32">
      <Container className="flex flex-col items-center gap-8">
        <Bo pose="thinking" size={96} />
        <ul className="flex max-w-[980px] flex-wrap justify-center gap-3">
          {MORE.map((m) => (
            <li key={m} className="flex items-center gap-2 rounded-full bg-white py-3 pr-6 pl-4 text-[17px] font-bold sm:text-[19px]">
              <span className="grid size-6 place-items-center rounded-full bg-accent text-white"><Check aria-hidden className="size-4" strokeWidth={3} /></span>{m}
            </li>
          ))}
          <li className="flex items-center px-3 text-[19px] font-bold text-accent-text">and a lot more!</li>
        </ul>
      </Container>
    </section>
  );
}

/* ---------- no real money ---------- */

function NoRealMoney() {
  return (
    <section aria-labelledby="real-title" className="mt-28 sm:mt-40">
      <Container>
        <div className="relative grid items-center gap-12 overflow-hidden rounded-[40px] bg-accent px-6 pt-14 sm:px-12 lg:grid-cols-2 lg:rounded-[60px] lg:px-16 lg:pt-0">
          <div aria-hidden className="absolute inset-0 bg-[radial-gradient(circle_at_15%_0%,rgb(255_255_255/0.22),transparent_45%),radial-gradient(circle_at_100%_100%,rgb(0_0_0/0.12),transparent_50%)]" />
          <div className="relative flex flex-col items-start gap-4 lg:py-20">
            <h2 id="real-title" className="sr-only">No real money</h2>
            {[['No bank account', '-rotate-2'], ['No card', 'rotate-2 ml-4'], ['No real money', '-rotate-1']].map(([t, r]) => (
              <span key={t} className={`headline inline-block rounded-full bg-white px-7 py-3 text-[clamp(32px,4.6vw,62px)] text-accent-text shadow-[0_6px_0_rgb(0_0_0/0.08)] ${r}`}>{t}</span>
            ))}
            <p className="mt-6 max-w-[30rem] text-[19px] leading-[1.5] font-semibold text-white">
              kinomy dollars only exist inside your family&rsquo;s economy. Nothing to link, nothing to lose, and nothing to
              cash out. The prices are real; the money isn&rsquo;t.
            </p>
          </div>
          <div className="relative mx-auto w-full max-w-[400px] self-end">
            <PhoneShot
              src="/screens/parent.webp"
              width={780}
              height={1640}
              alt="The Park family bank on Alex's phone, showing unlimited bank balance, Send and Charge buttons, and family activity."
              className="relative mx-auto -mb-24 w-[min(300px,72vw)]"
            />
            <Bo pose="saving" size={170} className="absolute bottom-6 -left-6 w-[120px] sm:-left-14 sm:w-[170px]" />
          </div>
        </div>
      </Container>
    </section>
  );
}

/* ---------- open source ---------- */

function OpenSource() {
  return (
    <section aria-labelledby="source-title" className="mt-32 sm:mt-48">
      <Container className="flex flex-col items-center text-center">
        <div className="relative">
          <Sparks className="absolute -top-2 -left-16 w-14 -rotate-12" />
          <Bo pose="celebrating" size={220} className="w-[170px] sm:w-[220px]" />
          <Sparks className="absolute top-6 -right-16 w-14 rotate-[100deg]" />
        </div>
        <h2 id="source-title" className="headline mt-2 inline-block -rotate-1 rounded-full bg-accent px-9 py-3 text-[clamp(36px,5vw,64px)] text-white">open source</h2>
        <div className="-mt-1 flex flex-wrap justify-center">
          <span className="headline inline-block rotate-[3deg] rounded-full bg-accent px-7 py-2.5 text-[clamp(26px,3.4vw,44px)] text-white ring-4 ring-bg">self-hostable</span>
          <span className="headline -ml-3 inline-block -rotate-[4deg] rounded-full bg-accent px-7 py-2.5 text-[clamp(26px,3.4vw,44px)] text-white ring-4 ring-bg">real ledger</span>
        </div>
        <p className="mt-10 max-w-[48rem] text-[clamp(19px,2vw,25px)] leading-[1.45] font-medium">
          The money isn&rsquo;t real, but the rules are. kinomy is open source under the AGPL, so you can read every rule
          that moves money, run it on your own server, or help make it better.
        </p>
        <a href={LINKS.github} className={`${pill.dark} mt-10`}><GitHubMark className="size-6" />Read the source</a>
        <a href={LINKS.license} className="mt-5 text-[16px] font-semibold text-muted underline-offset-4 hover:underline">GNU AGPL v3.0 licence</a>
      </Container>
    </section>
  );
}

/* ---------- Sam's week ---------- */

const POSE = { allowance: 'celebrating', chore: 'chores', savings: 'saving', store: 'card', send: 'tossing' };

function WeekCard({ w }) {
  return (
    <li className="relative flex w-[300px] shrink-0 flex-col rounded-[36px] bg-white px-7 pt-7 pb-12 text-left sm:w-[420px] sm:px-9">
      <div className="flex items-center gap-4">
        <span className="-mt-[72px] grid size-[96px] shrink-0 place-items-center overflow-hidden rounded-full bg-cream ring-[6px] ring-white">
          <Bo pose={POSE[w.id]} size={84} />
        </span>
        <span className="min-w-0">
          <span className="block truncate text-[22px] font-bold sm:text-[24px]">{w.title}</span>
          <span className="block truncate text-[15px] font-semibold text-accent-text">{w.day} · {w.who}</span>
        </span>
      </div>
      <p className="mt-6 text-[17px] leading-[1.6] sm:text-[18px]">{w.detail}</p>
      <span className="money absolute -right-2 -bottom-3 rounded-[16px] bg-gold px-4 py-2 text-[22px] font-extrabold">
        {w.id === 'savings' ? `${usd(-w.cents)} saved` : signed(w.cents)}
      </span>
    </li>
  );
}

function SamsWeek() {
  return (
    <section id="week" aria-labelledby="week-title" className="mt-32 scroll-mt-28 sm:mt-48">
      <Container>
        <div className="relative flex items-end justify-between">
          <h2 id="week-title" className="headline text-[clamp(56px,8.5vw,108px)]">sam&rsquo;s week.</h2>
          <Swoosh className="mr-[-2%] hidden w-24 sm:block" />
        </div>
        <p className="mt-4 max-w-[36rem] text-[19px] text-muted">
          Allowance on Friday, a chore on Saturday, and a few choices after that. Here&rsquo;s how money moves in one teen&rsquo;s week.
        </p>
      </Container>
      <Container className="mt-10">
        <div className="group relative overflow-hidden rounded-[40px] bg-accent pt-24 pb-16 lg:rounded-[60px]">
          <div aria-hidden className="absolute inset-0 bg-[radial-gradient(circle_at_80%_0%,rgb(255_255_255/0.2),transparent_45%)]" />
          <ul aria-label="Sam's week, oldest first" className="relative flex w-max animate-marquee gap-8 pl-8 group-hover:[animation-play-state:paused] group-focus-within:[animation-play-state:paused]">
            {WEEK.map((w) => <WeekCard key={w.id} w={w} />)}
            {WEEK.map((w) => <WeekCard key={`${w.id}-again`} w={w} />)}
          </ul>
        </div>
        <p className="mt-4 text-center text-[14px] text-muted">The Park family&rsquo;s example week. Sam ends it with {usd(CASH)} in cash and {usd(SAVINGS)} saved.</p>
      </Container>
    </section>
  );
}

/* ---------- for parents ---------- */

const PARENT_CONTROLS = [
  'Allowances, weekly or monthly',
  'Chores and what they pay',
  'Your family’s savings rate',
  'Daily sending limits',
  'Freezing a wallet',
  'Store items and prices',
  'Trading and shorting, per kid',
  'Investing caps',
  'Sign-in codes and PIN resets',
];

const KIDS = {
  Sam: { cash: CASH, savings: SAVINGS, chore: CHORES[0] },
  Jamie: { cash: 3300, savings: 0, chore: CHORES[1] },
};

function Money({ cents, unit }) {
  const [whole, frac] = usd(cents).slice(1).split('.');
  return (
    <span className="money flex items-baseline font-extrabold tracking-[-0.04em]">
      <span className="text-[26px]">$</span>
      <span className="text-[clamp(44px,5vw,60px)] leading-none">{whole}</span>
      <span className="text-[26px]">.{frac}</span>
      {unit && <span className="ml-1 text-[15px] tracking-normal">{unit}</span>}
    </span>
  );
}

function ForParents() {
  const [kid, setKid] = useState('Sam');
  const k = KIDS[kid];
  const tiles = [
    ['Cash', k.cash, null, 'in the wallet'],
    ['Savings', k.savings, null, `earns ${SAVINGS_RATE} a year`],
    ['Allowance', 1500, '/wk', 'every Friday'],
    ['Chore', k.chore.cents, null, k.chore.title.toLowerCase()],
  ];
  return (
    <section id="parents" aria-labelledby="parents-title" className="mt-32 scroll-mt-28 sm:mt-48">
      <Container>
        <div className="relative">
          <h2 id="parents-title" className="headline text-[clamp(56px,8.5vw,108px)]">for parents.</h2>
          <Sparks className="absolute top-0 right-0 w-14 rotate-45" />
        </div>
        <div className="mt-10 grid gap-5 lg:grid-cols-[minmax(0,400px)_minmax(0,1fr)]">
          <div className="relative rounded-[40px] bg-accent px-8 pt-10 pb-10 text-white lg:rounded-[51px]">
            <span className="-ml-12 inline-flex -rotate-[8deg] items-center gap-2 rounded-full bg-ink py-3 pr-6 pl-5 text-[22px] font-bold">
              <Heart aria-hidden className="size-5 fill-gold text-gold" />you&rsquo;re the bank
            </span>
            <p className="headline mt-8 flex items-baseline gap-2"><span className="text-[110px] leading-none">∞</span><span className="text-[44px]">balance</span></p>
            <p className="mt-2 text-[16px] font-semibold text-white/85">Money enters the family economy when you pay it out.</p>
            <ul className="mt-8 flex flex-col gap-3.5">
              {PARENT_CONTROLS.map((c) => (
                <li key={c} className="flex items-center gap-3 text-[18px] font-bold">
                  <span className="grid size-6 shrink-0 place-items-center rounded-full bg-white text-accent-text"><Check aria-hidden className="size-4" strokeWidth={3} /></span>{c}
                </li>
              ))}
            </ul>
          </div>

          <div className="grid gap-10 rounded-[40px] bg-white px-6 py-10 sm:px-10 lg:grid-cols-[auto_minmax(0,1fr)] lg:rounded-[51px] lg:py-14">
            <div className="flex flex-col gap-3">
              <h3 className="headline text-[44px] leading-[0.9] tracking-[-0.05em]">teen<br />accounts.</h3>
              <ul className="mt-5 flex flex-col items-start gap-3">
                {['Cash', 'Savings', 'Investing', 'Family store', 'Paying siblings'].map((t) => (
                  <li key={t} className="flex items-center gap-2 rounded-full bg-accent py-2.5 pr-6 pl-3 text-[18px] font-bold text-white">
                    <Plus aria-hidden className="size-5 rounded-full bg-white/25 p-0.5" strokeWidth={3} />{t}
                  </li>
                ))}
              </ul>
            </div>
            <div className="flex flex-col gap-5">
              <div className="flex items-center justify-center gap-3 text-[20px] font-bold">
                <span className={kid === 'Sam' ? '' : 'text-muted'}>Sam</span>
                <button type="button" role="switch" aria-checked={kid === 'Jamie'} aria-label="Show Jamie instead of Sam"
                  onClick={() => setKid((s) => (s === 'Sam' ? 'Jamie' : 'Sam'))}
                  className={`relative h-8 w-14 rounded-full transition-colors ${kid === 'Jamie' ? 'bg-accent' : 'bg-line-strong'}`}>
                  <span className={`absolute top-1 size-6 rounded-full bg-white shadow transition-[left] duration-200 ${kid === 'Jamie' ? 'left-7' : 'left-1'}`} />
                </button>
                <span className={kid === 'Jamie' ? '' : 'text-muted'}>Jamie</span>
              </div>
              <div className="grid gap-4 sm:grid-cols-2" aria-live="polite">
                {tiles.map(([title, cents, unit, note]) => (
                  <div key={title} className="flex flex-col gap-3 rounded-[28px] bg-surface-2 px-6 py-6">
                    <span className="headline text-[28px] tracking-[-0.03em] text-accent-text">{title}</span>
                    <span className="truncate text-[16px] font-bold text-ink-2">{note}</span>
                    <Money cents={cents} unit={unit} />
                  </div>
                ))}
              </div>
              <p className="text-center text-[14px] text-muted">Example numbers from the Park family.</p>
            </div>
          </div>
        </div>
      </Container>
    </section>
  );
}

/* ---------- FAQ ---------- */

function Faq() {
  return (
    <section id="faq" aria-labelledby="faq-title" className="mt-32 scroll-mt-28 sm:mt-48">
      <Container>
        <h2 id="faq-title" className="headline text-[clamp(56px,8.5vw,108px)]">FAQs</h2>
        <p className="mt-3 text-[19px] text-muted">
          Something else? <a href={LINKS.issues} className="font-bold text-accent-text underline-offset-4 hover:underline">Ask on GitHub</a>
        </p>
        <div className="mt-10 flex max-w-[1000px] flex-col gap-3">
          {FAQ.map(([q, a]) => (
            <details key={q} className="group rounded-[28px] bg-white px-6 sm:px-8">
              <summary className="flex cursor-pointer list-none items-center justify-between gap-6 py-6 text-[19px] font-bold marker:hidden sm:text-[21px] [&::-webkit-details-marker]:hidden">
                {q}
                <span className="grid size-9 shrink-0 place-items-center rounded-full bg-surface-2 transition-[transform,background-color] duration-200 group-open:rotate-45 group-open:bg-accent group-open:text-white">
                  <Plus aria-hidden className="size-5" strokeWidth={2.5} />
                </span>
              </summary>
              <p className="max-w-[48rem] pb-7 text-[17px] leading-[1.65] text-ink-2">{a}</p>
            </details>
          ))}
        </div>
      </Container>
    </section>
  );
}

/* ---------- footer ---------- */

function Footer() {
  const cols = [
    ['Product', [['#features', 'Features'], ['#week', 'How it works'], ['#parents', 'For parents'], ['#faq', 'FAQ']]],
    ['Use kinomy', [[LINKS.signUp, 'Create your family'], [LINKS.signIn, 'Sign in'], [LINKS.kidLogin, 'Teen sign-in with a code'], ['/app', 'Open the web app']]],
    ['Project', [[LINKS.github, 'Source code on GitHub'], [LINKS.docs, 'Documentation'], [LINKS.license, 'Licence (AGPL-3.0)'], [LINKS.issues, 'Report a problem']]],
  ];
  const badge = 'flex h-[60px] items-center gap-3 rounded-[12px] bg-navy px-5 text-left text-white ring-1 ring-white/20';
  return (
    <footer className="mt-32 sm:mt-48">
      <Container className="flex flex-col items-center">
        <div className="relative w-full max-w-[940px]">
          <Swoosh className="absolute -top-6 -right-4 w-20 sm:-right-10" />
          <Sparks className="absolute bottom-6 -left-4 w-14 -rotate-90 sm:-left-12" />
          <div className="flex flex-col items-center rounded-[48%_52%_44%_56%/58%_52%_48%_42%] bg-accent px-8 py-20 text-center text-white sm:py-28">
            <h2 className="headline text-[clamp(40px,6vw,76px)]">Works everywhere.</h2>
            <p className="mt-3 text-[clamp(18px,2vw,24px)] font-medium">Any modern browser, on phones, tablets and computers.</p>
            <a href={LINKS.signUp} className={`${pill.dark} mt-8`}>Create your family</a>
          </div>
        </div>
        <div className="mt-12 flex flex-wrap justify-center gap-4">
          <a href={LINKS.app} className={`${badge} transition-transform hover:scale-[1.03]`}>
            <Globe aria-hidden className="size-7 text-accent-text" />
            <span className="leading-tight"><span className="block text-[12px]">open the</span><span className="block text-[22px] font-bold">web app</span></span>
          </a>
          {['iPhone', 'Android'].map((p) => (
            <span key={p} className={`${badge} opacity-70`}>
              <Smartphone aria-hidden className="size-7" />
              <span className="leading-tight"><span className="block text-[12px]">in development</span><span className="block text-[22px] font-bold">{p} app</span></span>
            </span>
          ))}
        </div>
        <Bo pose="cheer" size={220} className="mt-14 w-[170px] sm:w-[220px]" />
      </Container>

      <div className="mt-2 bg-white">
        <Container className="grid gap-10 py-14 md:grid-cols-[1.3fr_repeat(3,1fr)]">
          <div className="flex flex-col gap-4">
            <Wordmark />
            <p className="max-w-[22rem] text-[15px] leading-relaxed text-muted">
              A family economy with simulated money. kinomy isn&rsquo;t a bank, a broker or a payment service, and nothing in
              it can become real money.
            </p>
          </div>
          {cols.map(([title, links]) => (
            <nav key={title} aria-label={title} className="flex flex-col gap-3 text-[16px]">
              <h2 className="font-bold">{title}</h2>
              {links.map(([href, label]) => <a key={label} href={href} className="text-muted transition-colors hover:text-ink">{label}</a>)}
            </nav>
          ))}
        </Container>
        <Container className="flex flex-wrap items-center justify-between gap-3 border-t border-line py-6 text-[14px] text-muted">
          <span>&copy; {new Date().getFullYear()} kinomy. Open source under the AGPL-3.0.</span>
          <span>No ads. Teens join without an email address.</span>
        </Container>
      </div>
    </footer>
  );
}
