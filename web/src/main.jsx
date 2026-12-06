import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { BrowserRouter } from 'react-router';
import { ClerkProvider } from '@clerk/react';
import App from './App.jsx';
import './index.css';

const PUBLISHABLE_KEY = import.meta.env.VITE_CLERK_PUBLISHABLE_KEY;

// Clerk's prebuilt screens in Cobalt.
const appearance = {
  variables: {
    colorPrimary: '#3366FF',
    colorPrimaryForeground: '#FFFFFF',
    colorBackground: '#161A26',
    colorForeground: '#F4F6FB',
    colorMutedForeground: '#98A0B3',
    colorInput: '#232A3B',
    colorInputForeground: '#F4F6FB',
    colorNeutral: '#F4F6FB',
    colorDanger: '#F87171',
    colorBorder: '#232A3B',
    fontFamily: 'Inter, ui-sans-serif, system-ui, sans-serif',
    borderRadius: '16px',
  },
  elements: {
    cardBox: { boxShadow: 'none', borderRadius: '28px' },
    formButtonPrimary: { borderRadius: '999px', height: '46px', fontSize: '16px', color: '#FFFFFF' },
    socialButtonsBlockButton: { border: '1px solid #232A3B' },
    footer: { background: '#161A26' },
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
