import { Mascot } from '../../components/ui.jsx';

export function Wordmark({ className = '' }) {
  return <span className={`display text-[24px] ${className}`}>kinomy</span>;
}

/**
 * Signed-out pages (sign in, sign up, teen sign-in, invites). They use the
 * public site's paper theme, so the step from the site into the app is one
 * continuous place. Bo sits beside the form on wide screens.
 */
export default function AuthLayout({ children, pose = 'waving', aside }) {
  return (
    <div data-theme="paper" className="flex min-h-dvh flex-col bg-bg text-ink">
      {/* A plain link: the public site at / is outside the app's router. */}
      <header className="mx-auto flex w-full max-w-[1080px] items-center justify-between px-5 py-4 sm:px-8">
        <a href="/" className="flex items-center gap-2" aria-label="kinomy home">
          <Mascot pose="peeking" size={40} eager />
          <Wordmark />
        </a>
        <a href="/" className="text-[14px] font-semibold text-ink-2 hover:text-ink">About kinomy</a>
      </header>
      <div className="mx-auto grid w-full max-w-[1080px] flex-1 items-center gap-12 px-5 pt-4 pb-16 sm:px-8 lg:grid-cols-[1fr_420px] lg:gap-20">
        <aside className="hidden flex-col gap-6 lg:flex">
          <Mascot pose={pose} size={180} eager />
          {aside ?? (
            <>
              <h1 className="display max-w-[13ch] text-[52px] leading-[1]">Your family&rsquo;s own little economy.</h1>
              <p className="max-w-[28rem] text-[17px] leading-relaxed text-ink-2">
                Parents are the bank. Teens earn, spend, save and invest. All of it simulated money, none of it a game.
              </p>
            </>
          )}
        </aside>
        <main className="animate-rise mx-auto w-full max-w-[420px]">{children}</main>
      </div>
      <footer className="mx-auto w-full max-w-[1080px] px-5 pb-6 text-[13px] text-muted sm:px-8">
        Simulated money only. No cards, no bank links, no cash-outs.
      </footer>
    </div>
  );
}
