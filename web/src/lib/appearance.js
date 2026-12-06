// The app's theme: "night" (default), "paper", or "system". public/theme-init.js
// applies the saved choice before first paint; this keeps it in sync after.
const KEY = 'kinomy.appearance';
const media = () => window.matchMedia('(prefers-color-scheme: light)');

export function getAppearance() {
  try { return localStorage.getItem(KEY) || 'night'; } catch { return 'night'; }
}

export function applyAppearance(value = getAppearance()) {
  const paper = value === 'paper' || (value === 'system' && media().matches);
  const root = document.documentElement;
  if (paper) root.dataset.theme = 'paper';
  else delete root.dataset.theme;
  document.querySelector('meta[name=theme-color]')?.setAttribute('content', paper ? '#f8f7f2' : '#0d111b');
}

export function setAppearance(value) {
  try { localStorage.setItem(KEY, value); } catch { /* private mode: still apply for this visit */ }
  applyAppearance(value);
}

/** Follow the OS when the choice is "system". Returns an unsubscribe function. */
export function watchSystemAppearance() {
  const q = media();
  const on = () => { if (getAppearance() === 'system') applyAppearance('system'); };
  q.addEventListener('change', on);
  return () => q.removeEventListener('change', on);
}
