import { Wordmark } from '../auth/AuthLayout.jsx';
import { useFamily } from '../../state/FamilyProvider.jsx';

export default function OnboardingLayout({ children }) {
  const { signOut } = useFamily();
  return (
    <div className="flex min-h-dvh flex-col">
      <header className="flex items-center justify-between px-6 py-5">
        <Wordmark />
        <button type="button" onClick={signOut} className="text-[15px] font-medium text-muted hover:text-ink">Sign out</button>
      </header>
      <main className="flex flex-1 items-start justify-center px-5 pt-6 pb-16 sm:items-center sm:pt-0">
        <div className="animate-rise w-full max-w-[440px]">{children}</div>
      </main>
    </div>
  );
}
