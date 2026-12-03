import { Link } from 'react-router';
import { Mascot } from '../../components/ui.jsx';

export function Wordmark({ className = '' }) {
  return <span className={`display text-[28px] ${className}`}>kinomy</span>;
}

/** Signed-out pages: brand on the left (wide screens), content on the right. */
export default function AuthLayout({ children }) {
  return (
    <div className="grid min-h-dvh lg:grid-cols-[1.1fr_1fr]">
      <aside className="relative hidden overflow-hidden bg-[radial-gradient(120%_90%_at_10%_0%,#1b2a66_0%,#0b0d14_60%)] p-12 lg:flex lg:flex-col lg:justify-between">
        <Link to="/"><Wordmark className="text-[32px]" /></Link>
        <div className="flex max-w-lg flex-col gap-6">
          <Mascot size={140} />
          <h1 className="display text-[56px]">Your family&rsquo;s own economy.</h1>
          <p className="text-[18px] leading-relaxed text-muted">
            Parents are the bank. Teens earn from chores, get an allowance, pay each other, and watch their savings earn interest.
            All pretend money, all real habits.
          </p>
        </div>
        <p className="text-[13px] text-muted">Pretend money only. No cards, no bank links, no cash-outs.</p>
      </aside>
      <main className="flex flex-col items-center justify-center gap-8 px-5 py-10">
        <Link to="/" className="lg:hidden"><Wordmark /></Link>
        <div className="animate-rise w-full max-w-[420px]">{children}</div>
      </main>
    </div>
  );
}
