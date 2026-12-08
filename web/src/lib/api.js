// Talks to the kinomy API (same origin). Every call carries the Clerk session
// token. Money rules live on the server; this only sends requests.
import { ApiError } from './errors.js';

let tokenGetter = async () => null;
/** Set once Clerk is loaded (see AuthBridge). */
export function setTokenGetter(fn) {
  tokenGetter = fn;
}
export const getToken = () => tokenGetter();

const REQUEST_TIMEOUT_MS = 20_000;

function buildUrl(url, params) {
  if (!params) return url;
  const qs = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v !== undefined && v !== null) qs.set(k, String(v));
  }
  const s = qs.toString();
  return s ? `${url}?${s}` : url;
}

async function send({ method = 'GET', url, data, params, responseType = 'json' }) {
  const headers = {};
  if (url.startsWith('/api/')) {
    const token = await tokenGetter();
    if (token) headers.Authorization = `Bearer ${token}`;
    // Dev server with VITE_DEV_AUTH=1 only (the API trusts this header only under KINOMY_DEV_AUTH).
    if (import.meta.env.DEV && import.meta.env.VITE_DEV_AUTH === '1' && token) headers['X-Dev-User'] = token;
  }

  let body;
  if (data !== undefined) {
    if (data instanceof FormData) {
      body = data;
    } else {
      headers['Content-Type'] = 'application/json';
      body = JSON.stringify(data);
    }
  }

  let res;
  try {
    const signal = typeof AbortSignal !== 'undefined' && AbortSignal.timeout
      ? AbortSignal.timeout(REQUEST_TIMEOUT_MS)
      : undefined;
    res = await fetch(buildUrl(url, params), { method, headers, body, signal });
  } catch {
    throw new ApiError(0, { error: 'network' });
  }

  if (!res.ok) {
    const payload = await res.json().catch(() => ({}));
    throw new ApiError(res.status, payload || {});
  }
  if (responseType === 'blob') return res.blob();
  return res.json();
}

/** POST /api/rpc/<fn>; see server/src/routes/rpc.js for each function's arguments. */
export const rpc = (fn, args = {}) => send({ method: 'POST', url: `/api/rpc/${fn}`, data: args });

/**
 * POST /api/rpc/batch: runs multiple read-only RPCs in one HTTP request and one
 * READ ONLY DB transaction. Returns [{ ok: true, data } | { ok: false, error }].
 * Falls back to parallel individual rpc() calls if the endpoint isn't available.
 */
export async function rpcBatchSettled(calls) {
  if (!calls.length) return [];
  if (calls.length === 1) {
    try {
      return [{ ok: true, data: await rpc(calls[0].fn, calls[0].args) }];
    } catch (error) {
      return [{ ok: false, error }];
    }
  }
  try {
    const { results } = await send({
      method: 'POST',
      url: '/api/rpc/batch',
      data: { calls: calls.map(({ fn, args }) => ({ fn, args: args || {} })) },
    });
    return results.map((r) => (r.ok
      ? { ok: true, data: r.data }
      : { ok: false, error: new ApiError(r.status || 422, r.data || {}) }));
  } catch (err) {
    if (err instanceof ApiError && err.status === 404) {
      return Promise.all(calls.map(({ fn, args }) =>
        rpc(fn, args).then((data) => ({ ok: true, data }), (error) => ({ ok: false, error }))));
    }
    throw err;
  }
}

/** Runs multiple read-only RPCs in one request, throwing the first error if any fails. */
export async function rpcBatch(calls) {
  const settled = await rpcBatchSettled(calls);
  return settled.map((r) => {
    if (!r.ok) throw r.error;
    return r.data;
  });
}

// In-memory LRU object-URL cache for private photos (keyed by immutable photo_path
// or occurrence id). Keeps store tiles and chore photos instant across tab switches.
const PHOTO_CACHE_MAX = 80;
const photoUrls = new Map();
const photoInflight = new Map();

export function getCachedPhotoUrl(cacheKey) {
  const hit = photoUrls.get(cacheKey);
  if (!hit) return null;
  photoUrls.delete(cacheKey);
  photoUrls.set(cacheKey, hit);
  return hit;
}

export function loadCachedPhotoUrl(cacheKey, fetchBlob) {
  const hit = getCachedPhotoUrl(cacheKey);
  if (hit) return Promise.resolve(hit);
  let pending = photoInflight.get(cacheKey);
  if (!pending) {
    pending = fetchBlob()
      .then((blob) => {
        const url = URL.createObjectURL(blob);
        photoUrls.set(cacheKey, url);
        while (photoUrls.size > PHOTO_CACHE_MAX) {
          const [oldestKey, oldestUrl] = photoUrls.entries().next().value;
          photoUrls.delete(oldestKey);
          URL.revokeObjectURL(oldestUrl);
        }
        return url;
      })
      .finally(() => photoInflight.delete(cacheKey));
    photoInflight.set(cacheKey, pending);
  }
  return pending;
}

export function clearPhotoCache() {
  for (const url of photoUrls.values()) URL.revokeObjectURL(url);
  photoUrls.clear();
  photoInflight.clear();
}

/** A fresh key for one user intent (one press of Pay). Reuse it on retries. */
export const newIdempotencyKey = () => crypto.randomUUID();

export const api = {
  // Market data (see server/src/routes/market.js)
  marketBars: (familyId, symbol, range, interval) =>
    send({ method: 'GET', url: '/api/market/bars', params: { family_id: familyId, symbol, range, interval: interval || undefined } }),
  marketStats: (familyId, symbol) =>
    send({ method: 'GET', url: '/api/market/stats', params: { family_id: familyId, symbol } }),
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
