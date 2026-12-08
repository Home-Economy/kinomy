import { Suspense, lazy, useEffect } from 'react';
import { Navigate, Route, Routes, useLocation } from 'react-router';
import { useAuth } from '@clerk/react';
import { setTokenGetter } from './lib/api.js';
import { FullScreenSpinner } from './components/ui.jsx';
import { PinProvider } from './components/PinProvider.jsx';
import { FamilyProvider } from './state/FamilyProvider.jsx';
import { savePendingInvite } from './lib/pendingInvite.js';
import SignedInApp from './SignedInApp.jsx';

const SignedOutRoutes = lazy(() => import('./pages/auth/SignedOutRoutes.jsx'));

export default function App() {
  const { isLoaded, isSignedIn, getToken } = useAuth();
  const location = useLocation();

  useEffect(() => {
    setTokenGetter(() => getToken());
  }, [getToken]);

  // An invite link (/join?token=...) is remembered across signing up.
  useEffect(() => {
    if (location.pathname === '/join') {
      const token = new URLSearchParams(location.search).get('token');
      if (token) savePendingInvite(token);
    }
  }, [location]);

  if (!isLoaded) return <FullScreenSpinner />;
  if (!isSignedIn) return <Suspense fallback={<FullScreenSpinner />}><SignedOutRoutes /></Suspense>;

  return (
    <PinProvider>
      <FamilyProvider>
        <Routes>
          <Route path="/sign-in/*" element={<Navigate to="/" replace />} />
          <Route path="/sign-up/*" element={<Navigate to="/" replace />} />
          <Route path="/*" element={<SignedInApp />} />
        </Routes>
      </FamilyProvider>
    </PinProvider>
  );
}
