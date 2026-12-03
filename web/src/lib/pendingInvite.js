// An invite link that hasn't been used yet. Kept up to 7 days (the longest
// invite lifetime) so it survives signing up; the server decides if it works.
const KEY = 'kinomy.pendingInvite';
const MAX_AGE = 7 * 24 * 3600 * 1000;

export function savePendingInvite(token) {
  localStorage.setItem(KEY, JSON.stringify({ token, at: Date.now() }));
}

export function loadPendingInvite() {
  try {
    const v = JSON.parse(localStorage.getItem(KEY));
    if (v?.token && Date.now() - v.at < MAX_AGE) return v.token;
  } catch { /* fall through */ }
  localStorage.removeItem(KEY);
  return null;
}

export const clearPendingInvite = () => localStorage.removeItem(KEY);

/** Accepts a bare code or a kinomy://join?token= / https://…/join?token= link. */
export function extractToken(text, param = 'token') {
  const t = text.trim();
  const m = t.match(new RegExp(`[?&]${param}=([A-Za-z0-9_-]+)`));
  return m ? m[1] : t;
}
