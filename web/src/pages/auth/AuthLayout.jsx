import { Mascot } from '../../components/ui.jsx';

export function Wordmark({ className = '' }) {
  return <span className={`display text-[26px] tracking-[-0.04em] ${className}`}>kinomy</span>;
}

const RULES = [
  ['Parent-run bank', 'Allowances, chores, limits and store prices stay under your PIN.'],
  ['Simulated dollars only', 'No bank accounts, no real cards, and nothing to cash out.'],
  ['Built for real habits', 'Teens earn, save with interest, pay siblings, and track live prices.'],
];

/** Signed-out pages: a clean hairline header and a calm two-column editorial frame. */
export default function AuthLayout({ children }) {
  return (
    <div className="flex min-h-dvh flex-col bg-bg">
      {/* A plain link: the landing page at / is outside the app's router. */}
      <header className="border-b border-divider">
        <div className="mx-auto flex w-full max-w-[1080px] items-center justify-between px-5 py-4 sm:px-8">
          <a href="/" className="flex items-center gap-2.5" aria-label="kinomy home">
            <Mascot pose="peeking" size={40} />
            <Wordmark className="text-[24px]" />
          </a>
          <a href="/" className="text-[14px] font-medium text-muted transition hover:text-ink">
            Back to site
          </a>
        </div>
      </header>

      <div className="mx-auto grid w-full max-w-[1080px] flex-1 items-center gap-12 px-5 py-10 sm:px-8 lg:grid-cols-[1fr_420px] lg:gap-16">
        <aside className="hidden flex-col gap-8 lg:flex">
          <div className="flex flex-col gap-4">
            <h1 className="display text-[52px] tracking-[-0.035em]" style={{ lineHeight: 1.02 }}>
              Your family&rsquo;s own economy.
            </h1>
            <p className="max-w-[30rem] text-[17px] leading-relaxed text-muted">
              A quiet, capable family ledger. Teens earn from chores, get an allowance, pay each other, and watch their
              savings grow.
            </p>
          </div>
          <dl className="max-w-[28rem] divide-y divide-divider border-t border-divider">
            {RULES.map(([term, detail]) => (
              <div key={term} className="py-3.5">
                <dt className="text-[14px] font-semibold text-ink">{term}</dt>
                <dd className="mt-0.5 text-[14px] text-muted">{detail}</dd>
              </div>
            ))}
          </dl>
        </aside>
        <main className="animate-rise mx-auto w-full max-w-[420px]">{children}</main>
      </div>
    </div>
  );
}
