import { Wordmark } from '../auth/AuthLayout.jsx';
import { Mascot } from '../../components/ui.jsx';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** First steps after signing in: start or join a family, pick a PIN. */
export default function OnboardingLayout({ children }) {
  const { signOut } = useFamily();
  return (
    <div className="flex min-h-dvh flex-col">
      <header className="flex items-center justify-between px-5 py-4 sm:px-8">
        <span className="flex items-center gap-2"><Mascot pose="peeking" size={38} eager /><Wordmark /></span>
        <button type="button" onClick={signOut} className="rounded-md px-3 py-2 text-[14px] font-semibold text-muted hover:bg-surface-2 hover:text-ink">Sign out</button>
      </header>
      <main className="flex flex-1 items-start justify-center px-5 pt-6 pb-16 sm:items-center sm:pt-0">
        <div className="animate-rise w-full max-w-[420px]">{children}</div>
      </main>
    </div>
  );
}
