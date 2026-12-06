import { lazy, Suspense, useState } from 'react';
import { Navigate, Route, Routes, useLocation } from 'react-router';
import { useFamily } from './state/FamilyProvider.jsx';
import { Button, ErrorText, FullScreenSpinner, Mascot, SkeletonRows } from './components/ui.jsx';
import { loadPendingInvite } from './lib/pendingInvite.js';
import Shell from './components/Shell.jsx';
import FamilyStart from './pages/onboarding/FamilyStart.jsx';
import JoinFamily from './pages/onboarding/JoinFamily.jsx';
import SetPin from './pages/onboarding/SetPin.jsx';
import HomePage from './pages/home/HomePage.jsx';
import ChoresPage from './pages/chores/ChoresPage.jsx';
import KidsPage from './pages/kids/KidsPage.jsx';
import NotificationsPage from './pages/NotificationsPage.jsx';
import SettingsPage from './pages/settings/SettingsPage.jsx';
import StorePage from './pages/store/StorePage.jsx';
// The trading desk (charting library) and the register (QR scanner) load on demand.
const RegisterPage = lazy(() => import('./pages/register/RegisterPage.jsx'));
const InvestPage = lazy(() => import('./pages/invest/InvestPage.jsx'));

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
  if (inviteToken) return <JoinFamily token={inviteToken} onDone={() => setInviteToken(null)} />;
  if (family.phase === 'needsFamily') return <FamilyStart />;
  if (family.phase === 'needsPin') return <SetPin />;

  // The register is full screen, outside the app's navigation (parents only).
  if (family.isParent && location.pathname === '/register') return <Suspense fallback={<FullScreenSpinner />}><RegisterPage /></Suspense>;

  return (
    <Shell>
      <Routes>
        <Route path="/" element={<HomePage />} />
        <Route path="/chores" element={<ChoresPage />} />
        <Route path="/store" element={<StorePage />} />
        <Route path="/invest" element={<Suspense fallback={<SkeletonRows rows={4} />}><InvestPage /></Suspense>} />
        <Route path="/kids" element={family.isParent ? <KidsPage /> : <Navigate to="/" replace />} />
        <Route path="/notifications" element={<NotificationsPage />} />
        <Route path="/settings" element={<SettingsPage />} />
        <Route path="/join" element={<Navigate to="/" replace />} />
        <Route path="*" element={<Navigate to="/" replace />} />
      </Routes>
    </Shell>
  );
}
