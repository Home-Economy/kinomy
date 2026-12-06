// The order being drafted for each symbol, shared by the ticket (which writes
// it while Auto-sell or Loss limit is on) and the chart (which draws it as a
// position box and writes back when a handle is dragged).
//
// plan = { side: 'buy' | 'short', entry: string | null (null = market),
//          tp: string | null, sl: string | null, qty: string | null }
// Prices and quantities are decimal strings, as in the API.
import { useSyncExternalStore } from 'react';

const plans = new Map();
const listeners = new Set();

function emit() {
  for (const l of listeners) l();
}

function subscribe(l) {
  listeners.add(l);
  return () => listeners.delete(l);
}

export const getPlan = (symbol) => plans.get(symbol) ?? null;

/** Merges a patch into the symbol's plan; null clears it. */
export function setPlan(symbol, patch) {
  if (!symbol) return;
  const cur = plans.get(symbol);
  if (patch === null) {
    if (!cur) return;
    plans.delete(symbol);
  } else {
    const next = { side: 'buy', entry: null, tp: null, sl: null, qty: null, ...cur, ...patch };
    if (cur && Object.keys(next).every((k) => next[k] === cur[k])) return;
    plans.set(symbol, next);
  }
  emit();
}

export function usePlan(symbol) {
  return useSyncExternalStore(subscribe, () => getPlan(symbol));
}
