// Simple or Advanced investing, remembered on this device. Simple is the
// buy-and-hold view (balance, one chart, Buy and Sell); Advanced is the
// trading desk with order types, shorts and the closed-deal celebration.
import { useSyncExternalStore } from 'react';

const KEY = 'kinomy.investMode';
const listeners = new Set();

function read() {
  try { return localStorage.getItem(KEY) === 'advanced' ? 'advanced' : 'simple'; } catch { return 'simple'; }
}

export function setInvestMode(mode) {
  try { localStorage.setItem(KEY, mode); } catch { /* the choice just won't stick */ }
  for (const l of listeners) l();
}

const subscribe = (l) => {
  listeners.add(l);
  const onStorage = (e) => { if (e.key === KEY) l(); };
  window.addEventListener('storage', onStorage);
  return () => { listeners.delete(l); window.removeEventListener('storage', onStorage); };
};

export const useInvestMode = () => useSyncExternalStore(subscribe, read);
