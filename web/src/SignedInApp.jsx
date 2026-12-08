import { Suspense, useState } from 'react';
import { Navigate, Route, Routes, useLocation } from 'react-router';
import { useFamily } from './state/FamilyProvider.jsx';
import { Button, ErrorText, FullScreenSpinner, Mascot, Spinner } from './components/ui.jsx';
import { loadPendingInvite } from './lib/pendingInvite.js';
import Shell from './components/Shell.jsx';
import HomePage from './pages/home/HomePage.jsx';
import {
  ChoresPage,
  FamilyStart,
  InvestPage,
  JoinFamily,
  KidsPage,
  NotificationsPage,
  RegisterPage,
  SetPin,
  SettingsPage,
  StorePage,
} from './lib/routes.js';

const PageFallback = () => <div className="grid place-items-center py-24"><Spinner /></div>;

export default function SignedInApp() {
  const family = useFamily();
  const location = useLocation();
  // An invite link opened before signing in (or just now) takes priority.
  const [inviteToken, setInviteToken] = useState(loadPendingInvite);

  if (family.phase === 'loading') return <FullScreenSpinner />;
  if (family.phase === 'failed') {
    return (
      <div className="grid min-h-dvh place-items-center p-6">
        <div className="flex max-w-sm flex-col items-center gap-4 text-center">
          <Mascot pose="shrug" size={110} />
          <h1 className="display text-[28px]">Couldn&rsquo;t load kinomy</h1>
          <ErrorText error={family.failure} />
          <Button onClick={() => family.bootstrap()}>Try again</Button>
          <Button variant="ghost" onClick={family.signOut}>Sign out</Button>
        </div>
      </div>
    );
  }
  if (inviteToken) return <Suspense fallback={<FullScreenSpinner />}><JoinFamily token={inviteToken} onDone={() => setInviteToken(null)} /></Suspense>;
  if (family.phase === 'needsFamily') return <Suspense fallback={<FullScreenSpinner />}><FamilyStart /></Suspense>;
  if (family.phase === 'needsPin') return <Suspense fallback={<FullScreenSpinner />}><SetPin /></Suspense>;

  // The register is full screen, outside the app's navigation (parents only).
  if (family.isParent && location.pathname === '/register') {
    return <Suspense fallback={<FullScreenSpinner />}><RegisterPage /></Suspense>;
  }

  return (
    <Shell>
      <Suspense fallback={<PageFallback />}>
        <Routes>
          <Route path="/" element={<HomePage />} />
          <Route path="/chores" element={<ChoresPage />} />
          <Route path="/store" element={<StorePage />} />
          <Route path="/invest" element={<InvestPage />} />
          <Route path="/kids" element={family.isParent ? <KidsPage /> : <Navigate to="/" replace />} />
          <Route path="/notifications" element={<NotificationsPage />} />
          <Route path="/settings" element={<SettingsPage />} />
          <Route path="/join" element={<Navigate to="/" replace />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </Suspense>
    </Shell>
  );
}
