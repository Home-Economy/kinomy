import { useEffect, useRef, useState } from 'react';
import { ArrowRight, Menu, X } from 'lucide-react';
import { LINKS } from './data.js';
import { Phone, WalletScreen } from './mocks.jsx';
import Week from './Week.jsx';
import Economy from './Economy.jsx';
import Features from './Features.jsx';
import Perspectives from './Perspectives.jsx';
import { About, Faq, Trust } from './Trust.jsx';

/* kinomy's public site at /. The app itself lives at /app. Always the paper theme. */

export default function Landing() {
  return (
    <div className="overflow-x-clip">
      <a href="#top" className="sr-only z-50 rounded-md bg-accent px-3 py-2 text-on-accent focus:not-sr-only focus:fixed focus:top-3 focus:left-3">Skip to content</a>
      <Nav />
      <main id="top">
        <Hero />
        <Week />
        <Economy />
        <Features />
        <Perspectives />
        <Trust />
        <About />
        <Faq />
        <Closing />
      </main>
      <Footer />
    </div>
  );
}

/* ---------- shared ---------- */

export function Bo({ pose, size, className = '', eager = false }) {
  const height = pose === 'peeking' ? Math.round((size * 345) / 512) : size;
  return <img src={`/bo/${pose}.webp`} width={size} height={height} alt="" draggable={false} loading={eager ? 'eager' : 'lazy'} decoding="async" className={`select-none ${className}`} />;
}

export function Wordmark({ className = '' }) {
  return (
    <a href="/" className={`flex items-center gap-2 ${className}`} aria-label="kinomy home">
      <Bo pose="peeking" size={40} eager />
      <span className="display text-[25px] text-ink">kinomy</span>
    </a>
  );
}

// eslint-disable-next-line react-refresh/only-export-components
export const btn = {
  primary: 'inline-flex h-12 items-center justify-center gap-2 rounded-md bg-accent px-5 text-[16px] font-semibold text-on-accent transition-colors duration-150 hover:bg-accent-hover active:scale-[0.98]',
  secondary: 'inline-flex h-12 items-center justify-center gap-2 rounded-md border border-line-strong bg-surface px-5 text-[16px] font-semibold text-ink transition-colors duration-150 hover:border-control active:scale-[0.98]',
  text: 'inline-flex items-center gap-1.5 font-semibold text-accent-text underline-offset-4 hover:underline',
};

export function Container({ className = '', children }) {
  return <div className={`mx-auto w-full max-w-[1180px] px-5 sm:px-8 ${className}`}>{children}</div>;
}

/* ---------- nav ---------- */

const NAV = [
  ['#how', 'How it works'],
  ['#features', 'Features'],
  ['#parents', 'For parents'],
  ['#faq', 'FAQ'],
];

function Nav() {
  const [open, setOpen] = useState(false);
  const [scrolled, setScrolled] = useState(false);
  const panel = useRef(null);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 8);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    if (!open) return undefined;
    panel.current?.querySelector('a')?.focus();
    const onKey = (e) => { if (e.key === 'Escape') setOpen(false); };
    document.addEventListener('keydown', onKey);
    document.body.style.overflow = 'hidden';
    return () => { document.removeEventListener('keydown', onKey); document.body.style.overflow = ''; };
  }, [open]);

  return (
    <header className={`sticky top-0 z-40 border-b transition-colors duration-200 ${scrolled || open ? 'border-line bg-bg/90 backdrop-blur-md' : 'border-transparent bg-bg'}`}>
      <Container className="flex h-16 items-center justify-between gap-6">
        <Wordmark />
        <nav aria-label="Sections" className="hidden items-center gap-7 text-[15px] font-medium text-ink-2 lg:flex">
          {NAV.map(([href, label]) => <a key={href} href={href} className="transition-colors hover:text-ink">{label}</a>)}
          <a href={LINKS.github} className="transition-colors hover:text-ink">GitHub</a>
        </nav>
        <div className="flex items-center gap-1.5">
          <a href={LINKS.signIn} className="hidden h-10 items-center rounded-md px-3.5 text-[15px] font-semibold text-ink transition-colors hover:bg-surface-2 sm:inline-flex">Sign in</a>
          <a href={LINKS.signUp} className="hidden h-10 items-center rounded-md bg-ink px-4 text-[15px] font-semibold text-bg transition-opacity hover:opacity-90 sm:inline-flex">Create your family</a>
          <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-controls="mobile-menu"
            aria-label={open ? 'Close menu' : 'Open menu'}
            className="grid size-10 place-items-center rounded-md text-ink transition-colors hover:bg-surface-2 lg:hidden">
            {open ? <X className="size-5" /> : <Menu className="size-5" />}
          </button>
        </div>
      </Container>
      {open && (
        <div id="mobile-menu" ref={panel} className="animate-rise h-[calc(100dvh-4rem)] overflow-y-auto border-t border-line bg-bg lg:hidden">
          <Container className="flex flex-col py-4">
            <nav aria-label="Sections" className="flex flex-col">
              {[...NAV, [LINKS.github, 'GitHub']].map(([href, label]) => (
                <a key={href} href={href} onClick={() => setOpen(false)}
                  className="flex items-center justify-between border-b border-line py-4 text-[20px] font-semibold">
                  {label}<ArrowRight className="size-5 text-muted" />
                </a>
              ))}
            </nav>
            <div className="mt-6 grid gap-2">
              <a href={LINKS.signUp} className={btn.primary}>Create your family</a>
              <a href={LINKS.signIn} className={btn.secondary}>Sign in</a>
              <a href={LINKS.kidLogin} className="py-3 text-center text-[15px] font-semibold text-accent-text">I have a code from a parent</a>
            </div>
          </Container>
        </div>
      )}
    </header>
  );
}

/* ---------- hero ---------- */

function Hero() {
  return (
    <section aria-labelledby="hero-title" className="relative">
      <Container className="grid items-center gap-14 pt-10 pb-20 sm:pt-14 lg:grid-cols-[1.25fr_0.75fr] lg:gap-6 lg:pt-16 lg:pb-28">
        <div className="flex flex-col gap-7">
          <p className="flex items-center gap-2 text-[14px] font-semibold text-ink-2">
            <span aria-hidden className="size-2 rounded-full bg-bo" /> A family economy, with simulated money
          </p>
          <h1 id="hero-title" className="display text-[clamp(44px,6.4vw,82px)] leading-[0.96] tracking-[-0.04em]">
            Their first economy.<br />
            <span className="text-accent-text">Your family&rsquo;s rules.</span>
          </h1>
          <p className="max-w-[33rem] text-[18px] leading-[1.6] text-ink-2 sm:text-[19px]">
            Give your family its own little economy. Teens earn, spend, save and invest with simulated money, on an
            app that works like the real thing. You&rsquo;re the bank.
          </p>
          <div className="flex flex-wrap items-center gap-x-5 gap-y-3">
            <a href={LINKS.signUp} className={btn.primary}>Create your family <ArrowRight className="size-4" /></a>
            <a href="#how" className={`${btn.text} text-[16px]`}>See how it works</a>
          </div>
          <dl className="mt-2 grid max-w-[34rem] grid-cols-3 gap-4 border-t border-line pt-5 text-[13px]">
            {[['No bank account', 'Nothing to link'], ['No card', 'Nothing to lose'], ['No real money', 'Nothing to cash out']].map(([a, b]) => (
              <div key={a}><dt className="font-semibold text-ink">{a}</dt><dd className="text-muted">{b}</dd></div>
            ))}
          </dl>
        </div>

        <div className="relative mx-auto w-full max-w-[440px] lg:mr-0">
          <div aria-hidden className="absolute inset-x-0 top-[9%] bottom-[4%] rounded-[32px] bg-[#efe4cc]" />
          <div aria-hidden className="absolute inset-x-0 top-[9%] bottom-[4%] rounded-[32px] bg-[repeating-linear-gradient(180deg,transparent_0_31px,rgb(169_91_28/0.12)_31px_32px)]" />
          <Phone label="Example: Sam's wallet in kinomy, with $14.50 in cash, $5.00 in savings, and this week's allowance, chore, store and payment."
            className="relative mx-auto w-[min(300px,74vw)]">
            <WalletScreen />
          </Phone>
          <Bo pose="waving" size={168} eager className="absolute -bottom-2 -left-3 w-[30%] sm:-left-8 sm:w-[168px]" />
          <p className="relative mt-4 pl-[30%] text-right text-[12px] text-muted sm:pl-[150px]">The Park family&rsquo;s example wallet. Names and numbers are made up.</p>
        </div>
      </Container>
    </section>
  );
}

/* ---------- closing ---------- */

function Closing() {
  return (
    <section aria-labelledby="closing-title" className="border-t border-line">
      <Container className="grid items-end gap-10 py-20 md:grid-cols-[auto_1fr] md:gap-14 lg:py-28">
        <Bo pose="cheer" size={210} className="mx-auto w-[150px] md:w-[210px]" />
        <div className="flex flex-col gap-6 md:pb-6">
          <h2 id="closing-title" className="display max-w-[14ch] text-[clamp(38px,6vw,68px)] leading-[0.98]">Their financial future starts at home.</h2>
          <p className="max-w-[32rem] text-[18px] text-ink-2">Create a little economy of your own. Make a family, invite your teens, and set the first allowance. It takes a few minutes.</p>
          <div className="flex flex-wrap items-center gap-x-5 gap-y-3">
            <a href={LINKS.signUp} className={btn.primary}>Create your family <ArrowRight className="size-4" /></a>
            <a href={LINKS.kidLogin} className={`${btn.text} text-[16px]`}>I&rsquo;m a teen with a code</a>
          </div>
        </div>
      </Container>
    </section>
  );
}

/* ---------- footer ---------- */

function Footer() {
  const cols = [
    ['Product', [['#how', 'How it works'], ['#features', 'Features'], ['#parents', 'For parents'], ['#faq', 'FAQ']]],
    ['Use kinomy', [[LINKS.signUp, 'Create your family'], [LINKS.signIn, 'Sign in'], [LINKS.kidLogin, 'Teen sign-in with a code'], ['/app', 'Open the web app']]],
    ['Project', [[LINKS.github, 'Source code on GitHub'], [LINKS.docs, 'Documentation'], [LINKS.issues, 'Report a problem']]],
  ];
  return (
    <footer className="border-t border-line bg-surface-2/60">
      <Container className="grid gap-10 py-14 md:grid-cols-[1.3fr_repeat(3,1fr)]">
        <div className="flex flex-col gap-4">
          <Wordmark />
          <p className="max-w-[22rem] text-[14px] leading-relaxed text-muted">
            A family economy with simulated money. kinomy isn&rsquo;t a bank, a broker or a payment service, and nothing in
            it can become real money.
          </p>
        </div>
        {cols.map(([title, links]) => (
          <nav key={title} aria-label={title} className="flex flex-col gap-3 text-[14px]">
            <h2 className="font-semibold text-ink">{title}</h2>
            {links.map(([href, label]) => <a key={label} href={href} className="text-muted transition-colors hover:text-ink">{label}</a>)}
          </nav>
        ))}
      </Container>
      <Container className="flex flex-wrap items-center justify-between gap-3 border-t border-line py-6 text-[13px] text-muted">
        <span>&copy; {new Date().getFullYear()} kinomy. An independent project.</span>
        <span>Works in any modern browser, on phones, tablets and computers.</span>
      </Container>
    </footer>
  );
}
