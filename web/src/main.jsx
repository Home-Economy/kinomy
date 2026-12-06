import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { BrowserRouter } from 'react-router';
import { ClerkProvider } from '@clerk/react';
import App from './App.jsx';
import './index.css';
import { watchSystemAppearance } from './lib/appearance.js';

watchSystemAppearance();

const PUBLISHABLE_KEY = import.meta.env.VITE_CLERK_PUBLISHABLE_KEY;

// Clerk's prebuilt screens, drawn from the same tokens as the app (both themes).
const appearance = {
  variables: {
    colorPrimary: 'var(--k-accent)',
    colorPrimaryForeground: 'var(--k-on-accent)',
    colorBackground: 'var(--k-surface)',
    colorForeground: 'var(--k-ink)',
    colorMutedForeground: 'var(--k-muted)',
    colorMuted: 'var(--k-surface-2)',
    colorInput: 'var(--k-bg)',
    colorInputForeground: 'var(--k-ink)',
    colorNeutral: 'var(--k-ink)',
    colorDanger: 'var(--k-loss)',
    colorSuccess: 'var(--k-gain)',
    colorBorder: 'var(--k-line-strong)',
    colorRing: 'var(--k-accent-text)',
    fontFamily: 'Inter, ui-sans-serif, system-ui, sans-serif',
    fontSize: '15px',
    borderRadius: '12px',
  },
  elements: {
    cardBox: { boxShadow: 'none', borderRadius: '18px', border: '1px solid var(--k-line)' },
    formButtonPrimary: { height: '44px', fontSize: '15px', fontWeight: 600, boxShadow: 'none' },
    headerTitle: { fontFamily: 'Bricolage, Inter, sans-serif', fontWeight: 700, fontSize: '24px', letterSpacing: '-0.02em' },
    socialButtonsBlockButton: { border: '1px solid var(--k-line-strong)' },
    footer: { background: 'var(--k-surface)' },
  },
};

// The brand is lowercase; Clerk would otherwise title its screens "Kinomy".
const localization = {
  signIn: { start: { title: 'Sign in to kinomy', subtitle: 'Welcome back. Sign in to continue.' } },
  signUp: { start: { title: 'Create your kinomy account', subtitle: 'Parents start here, then make a family.' } },
};

createRoot(document.getElementById('root')).render(
  <StrictMode>
    <ClerkProvider publishableKey={PUBLISHABLE_KEY} appearance={appearance} localization={localization}
      signInUrl="/app/sign-in" signUpUrl="/app/sign-up" afterSignOutUrl="/"
      signInFallbackRedirectUrl="/app" signUpFallbackRedirectUrl="/app">
      {/* The app lives under /app; the landing page is a separate page at /. */}
      <BrowserRouter basename="/app">
        <App />
      </BrowserRouter>
    </ClerkProvider>
  </StrictMode>,
);
