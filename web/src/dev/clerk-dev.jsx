// Local development without Clerk keys. With KINOMY_DEV_AUTH=1, vite.config.js
// swaps '@clerk/react' for this module: you pick a user id on the sign-in page
// and it is sent as the bearer token, which the API trusts only when it also
// runs with KINOMY_DEV_AUTH=1 (refused in production).
/* eslint-disable react-refresh/only-export-components */
import { createContext, useCallback, useContext, useMemo, useState } from 'react';

const KEY = 'kinomy.devUser';
const Ctx = createContext(null);

export function ClerkProvider({ children }) {
  const [userId, setUserId] = useState(() => localStorage.getItem(KEY));
  const signInAs = useCallback((id) => {
    localStorage.setItem(KEY, id);
    setUserId(id);
  }, []);
  const signOut = useCallback(async () => {
    localStorage.removeItem(KEY);
    setUserId(null);
  }, []);
  const getToken = useCallback(async () => localStorage.getItem(KEY), []);
  const value = useMemo(() => ({ userId, signInAs, signOut, getToken }), [userId, signInAs, signOut, getToken]);
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useAuth() {
  const { userId, getToken, signOut } = useContext(Ctx);
  return { isLoaded: true, isSignedIn: !!userId, userId, getToken, signOut };
}

export function useClerk() {
  const { signOut } = useContext(Ctx);
  return { signOut, openUserProfile: () => {} };
}

export function useSignIn() {
  return {
    signIn: {
      ticket: async () => ({ error: new Error('Ticket sign-in needs Clerk (dev auth is on)') }),
      finalize: async () => ({}),
    },
  };
}

const PRESETS = [
  ['u_pat', 'Pat (parent, PIN 1111)'],
  ['u_kim', 'Kim (kid, PIN 1234)'],
  ['u_kai', 'Kai (kid, PIN 1234)'],
];

function DevSignIn() {
  const { signInAs } = useContext(Ctx);
  const [custom, setCustom] = useState('');
  const go = (id) => {
    signInAs(id);
    window.location.assign('/app');
  };
  return (
    <div className="flex w-full max-w-sm flex-col gap-3 rounded-[28px] bg-[#161A26] p-6 text-[#F4F6FB]">
      <h1 className="text-xl font-semibold">Dev sign-in</h1>
      <p className="text-sm text-[#98A0B3]">KINOMY_DEV_AUTH is on. Pick who to be.</p>
      {PRESETS.map(([id, label]) => (
        <button key={id} type="button" onClick={() => go(id)}
          className="rounded-full bg-[#3366FF] px-4 py-3 text-left font-medium">{label}</button>
      ))}
      <form className="flex gap-2" onSubmit={(e) => { e.preventDefault(); if (custom.trim()) go(custom.trim()); }}>
        <input value={custom} onChange={(e) => setCustom(e.target.value)} placeholder="any user id"
          className="min-w-0 flex-1 rounded-full bg-[#232A3B] px-4 py-2" />
        <button type="submit" className="rounded-full border border-[#232A3B] px-4">Go</button>
      </form>
    </div>
  );
}

export const SignIn = DevSignIn;
export const SignUp = DevSignIn;
