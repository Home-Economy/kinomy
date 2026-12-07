import { Mascot } from '../../components/ui.jsx';

export function Wordmark({ className = '' }) {
  return <span className={`display text-[28px] ${className}`}>kinomy</span>;
}

/** Signed-out pages: a slim header back to the landing page, the brand beside the content on wide screens. */
export default function AuthLayout({ children }) {
  return (
    <div className="relative flex min-h-dvh flex-col">
      <div aria-hidden className="pointer-events-none absolute -top-40 left-[-15%] h-[640px] w-[820px] bg-[radial-gradient(closest-side,rgba(51,102,255,0.18),transparent)]" />
      {/* A plain link: the landing page at / is outside the app's router. */}
      <header className="relative mx-auto flex w-full max-w-[1080px] items-center px-5 py-5 sm:px-8">
        <a href="/" className="flex items-center gap-2.5" aria-label="kinomy home">
          <Mascot pose="peeking" size={44} />
          <Wordmark className="text-[26px]" />
        </a>
      </header>
      <div className="relative mx-auto grid w-full max-w-[1080px] flex-1 items-center gap-12 px-5 pb-16 pt-4 sm:px-8 lg:grid-cols-[1fr_420px] lg:gap-20">
        <aside className="hidden flex-col gap-5 lg:flex">
          <h1 className="display text-[64px]" style={{ lineHeight: 0.98 }}>Your family&rsquo;s own economy.</h1>
          <p className="max-w-[30rem] text-[18px] leading-relaxed text-muted">
            Parents are the bank. Teens earn from chores, get an allowance, pay each other, and watch their savings earn
            interest. All pretend money, all real habits.
          </p>
          <p className="text-[14px] text-muted">Pretend money only. No cards, no bank links, no cash-outs.</p>
        </aside>
        <main className="animate-rise mx-auto w-full max-w-[420px]">{children}</main>
      </div>
    </div>
  );
}
