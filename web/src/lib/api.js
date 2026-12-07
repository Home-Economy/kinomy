// Talks to the kinomy API (same origin). Every call carries the Clerk session
// token. Money rules live on the server; this only sends requests.
import axios from 'axios';
import { ApiError } from './errors.js';

let tokenGetter = async () => null;
/** Set once Clerk is loaded (see AuthBridge). */
export function setTokenGetter(fn) {
  tokenGetter = fn;
}
export const getToken = () => tokenGetter();

const http = axios.create({ timeout: 20_000 });

http.interceptors.request.use(async (config) => {
  if (config.url.startsWith('/api/')) {
    const token = await tokenGetter();
    if (token) config.headers.Authorization = `Bearer ${token}`;
    // Dev server with VITE_DEV_AUTH=1 only (the API trusts this header only under KINOMY_DEV_AUTH).
    if (import.meta.env.DEV && import.meta.env.VITE_DEV_AUTH === '1' && token) config.headers['X-Dev-User'] = token;
  }
  return config;
});

async function send(config) {
  try {
    const { data } = await http(config);
    return data;
  } catch (err) {
    if (err.response) throw new ApiError(err.response.status, err.response.data || {});
    throw new ApiError(0, { error: 'network' });
  }
}

/** POST /api/rpc/<fn>; see server/src/routes/rpc.js for each function's arguments. */
export const rpc = (fn, args = {}) => send({ method: 'POST', url: `/api/rpc/${fn}`, data: args });

/** A fresh key for one user intent (one press of Pay). Reuse it on retries. */
export const newIdempotencyKey = () => crypto.randomUUID();

export const api = {
  // Market data (see server/src/routes/market.js)
  marketBars: (familyId, symbol, range, interval) =>
    send({ method: 'GET', url: '/api/market/bars', params: { family_id: familyId, symbol, range, interval: interval || undefined } }),
  marketQuote: (familyId, symbol) =>
    send({ method: 'GET', url: '/api/market/quote', params: { family_id: familyId, symbol } }),

  // Parent admin
  resetKidPassword: (familyId, kidId, password) =>
    send({ method: 'POST', url: `/api/families/${familyId}/kids/${kidId}/password`, data: { password } }),
  signOutKidEverywhere: (familyId, kidId) =>
    send({ method: 'POST', url: `/api/families/${familyId}/kids/${kidId}/sign-out-everywhere`, data: {} }),
  removeKid: (familyId, kidId, pin, idempotencyKey) =>
    send({ method: 'DELETE', url: `/api/families/${familyId}/kids/${kidId}`, data: { pin, idempotency_key: idempotencyKey } }),

  // Signed out
  invitePreview: (token) => send({ method: 'POST', url: '/auth/invite-preview', data: { token } }),
  kidSignup: (token, displayName, handle) =>
    send({ method: 'POST', url: '/auth/kid-signup', data: { token, display_name: displayName, handle } }),
  kidLogin: (code) => send({ method: 'POST', url: '/auth/kid-login', data: { code } }),

  // Chore photos
  uploadChorePhoto: (familyId, occurrenceId, file) => {
    const form = new FormData();
    form.append('photo', file);
    return send({ method: 'POST', url: `/api/families/${familyId}/chore-occurrences/${occurrenceId}/photo`, data: form });
  },
  chorePhotoBlob: (familyId, occurrenceId) =>
    send({ method: 'GET', url: `/api/families/${familyId}/chore-occurrences/${occurrenceId}/photo`, responseType: 'blob' }),

  // Store item photos
  uploadItemPhoto: (familyId, file) => {
    const form = new FormData();
    form.append('photo', file);
    return send({ method: 'POST', url: `/api/families/${familyId}/store-items/photo`, data: form });
  },
  itemPhotoBlob: (familyId, itemId) =>
    send({ method: 'GET', url: `/api/families/${familyId}/store-items/${itemId}/photo`, responseType: 'blob' }),
};
