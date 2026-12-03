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
    formButtonPrimary: { borderRadius: '999px', height: '46px', fontSize: '16px' },
  },
};

createRoot(document.getElementById('root')).render(
  <StrictMode>
    <ClerkProvider publishableKey={PUBLISHABLE_KEY} appearance={appearance}
      signInUrl="/sign-in" signUpUrl="/sign-up" afterSignOutUrl="/">
      <BrowserRouter>
        <App />
      </BrowserRouter>
    </ClerkProvider>
  </StrictMode>,
);
