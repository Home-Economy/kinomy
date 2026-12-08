// Lightweight in-memory SWR cache for tab data so switching between Home,
// Chores, Store, Invest, Kids, and Alerts renders immediately while refreshing.
const store = new Map();
const MAX_ENTRIES = 64;

export function getCached(key) {
  const hit = store.get(key);
  if (!hit) return undefined;
  store.delete(key);
  store.set(key, hit);
  return hit;
}

export function setCached(key, value) {
  store.delete(key);
  store.set(key, value);
  while (store.size > MAX_ENTRIES) {
    store.delete(store.keys().next().value);
  }
  return value;
}

export function clearScreenCaches() {
  store.clear();
}
