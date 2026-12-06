// Development only: stands in for @clerk/react when the dev server runs with
/* eslint-disable react-refresh/only-export-components */
// VITE_DEV_AUTH=1 (see vite.config.js). The API must run with KINOMY_DEV_AUTH=1,
// which trusts the X-Dev-User header; the server refuses that mode in production.
// Pick the user with ?dev_user=demo_sam (remembered), or ?dev_user= to sign out.
import { useSyncExternalStore } from 'react';

const KEY = 'kinomy.devUser';
const listeners = new Set();
const fromUrl = new URLSearchParams(location.search).get('dev_user');
if (fromUrl !== null) {
  if (fromUrl) localStorage.setItem(KEY, fromUrl);
  else localStorage.removeItem(KEY);
}
const current = () => localStorage.getItem(KEY) || import.meta.env.VITE_DEV_USER || null;
const set = (v) => {
  if (v) localStorage.setItem(KEY, v);
  else localStorage.setItem(KEY, '');
  listeners.forEach((l) => l());
};
const subscribe = (l) => { listeners.add(l); return () => listeners.delete(l); };

export function ClerkProvider({ children }) { return children; }

export function useAuth() {
  const userId = useSyncExternalStore(subscribe, current);
  return { isLoaded: true, isSignedIn: !!userId, userId, getToken: async () => current() };
}

export function useClerk() {
  return { signOut: async () => set(null), openUserProfile: () => alert('Clerk account settings (not available with dev auth)') };
}

export function useSignIn() {
  return { signIn: { ticket: async () => ({ error: { message: 'Not available with dev auth' } }), finalize: async () => null } };
}

function DevSignIn() {
  return (
    <div className="flex flex-col gap-3">
      <p className="text-[15px] text-muted">Dev auth: pick a demo user.</p>
      {['demo_alex', 'demo_sam', 'demo_jamie'].map((u) => (
        <button key={u} type="button" className="rounded-lg border px-4 py-3 text-left" onClick={() => set(u)}>{u}</button>
      ))}
    </div>
  );
}
export const SignIn = DevSignIn;
export const SignUp = DevSignIn;
