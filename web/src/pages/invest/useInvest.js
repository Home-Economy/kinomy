// Data for the trading pages: portfolio, market status, watchlist, open orders,
// and saved desk layout, all fetched in one batched round trip with SWR caching.
import { useCallback, useEffect, useState, useSyncExternalStore } from 'react';
import { rpc, rpcBatchSettled } from '../../lib/api.js';
import { getCached, setCached } from '../../lib/cache.js';
import { seedQuote } from '../../lib/market.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

export function useInvest() {
  const { familyId, versions } = useFamily();
  const cacheKey = familyId ? `invest:${familyId}` : null;
  const cached = cacheKey ? getCached(cacheKey) : undefined;

  const [state, setState] = useState(() => cached ?? {
    familyId,
    portfolio: null,
    status: null,
    watchlist: [],
    openOrders: [],
    savedLayout: undefined, // undefined = not loaded yet, null/object = loaded
  });
  const [error, setError] = useState(null);
  const [reloadKey, setReloadKey] = useState(0);

  // If the user switched families, immediately swap to that family's cached snapshot (or blank).
  const active = state.familyId === familyId
    ? state
    : (cached ?? { familyId, portfolio: null, status: null, watchlist: [], openOrders: [], savedLayout: undefined });

  const reload = useCallback(async ({ includeLayout = false } = {}) => {
    if (!familyId) return;
    try {
      const calls = [
        { fn: 'portfolio', args: { family_id: familyId } },
        { fn: 'market_status', args: { family_id: familyId } },
        { fn: 'watchlist', args: { family_id: familyId } },
        { fn: 'orders', args: { family_id: familyId, kid_id: null, status: 'open', before_seq: null, limit: 100 } },
      ];
      if (includeLayout) calls.push({ fn: 'desk_layout', args: {} });

      const settled = await rpcBatchSettled(calls);
      const [pRes, sRes, wRes, oRes, lRes] = settled;
      if (!pRes.ok) throw pRes.error;
      if (!sRes.ok) throw sRes.error;
      if (!wRes.ok) throw wRes.error;
      if (!oRes.ok) throw oRes.error;

      const p = pRes.data;
      const s = sRes.data;
      const w = wRes.data;
      const o = oRes.data;
      p.positions.forEach(seedQuote);
      w.items.forEach(seedQuote);

      setState((prev) => {
        const nextLayout = includeLayout
          ? (lRes?.ok ? (lRes.data?.layout ?? null) : null)
          : (prev.familyId === familyId ? prev.savedLayout : null);
        const next = {
          familyId,
          portfolio: p,
          status: s,
          watchlist: w.items,
          openOrders: o.orders,
          savedLayout: nextLayout,
        };
        setCached(`invest:${familyId}`, next);
        return next;
      });
      setError(null);
      setReloadKey((k) => k + 1);
    } catch (err) {
      setError(err);
    }
  }, [familyId]);

  // Initial load for a family includes desk_layout in the same single batch;
  // subsequent realtime reloads skip re-fetching desk_layout.
  useEffect(() => {
    const needLayout = active.savedLayout === undefined;
    reload({ includeLayout: needLayout }); // eslint-disable-line react-hooks/set-state-in-effect
  }, [reload, versions.invest]); // eslint-disable-line react-hooks/exhaustive-deps

  const setWatchlist = useCallback((items) => {
    setState((prev) => {
      const next = { ...prev, watchlist: items };
      if (cacheKey) setCached(cacheKey, next);
      return next;
    });
  }, [cacheKey]);

  return {
    portfolio: active.portfolio,
    status: active.status,
    watchlist: active.watchlist,
    setWatchlist,
    openOrders: active.openOrders,
    savedLayout: active.savedLayout,
    error,
    reload,
    reloadKey,
  };
}

/** Finished orders, newest first, a page at a time. */
export function useOrderHistory() {
  const { familyId, versions } = useFamily();
  const [items, setItems] = useState(null);
  const [next, setNext] = useState(null);

  useEffect(() => {
    let alive = true;
    rpc('orders', { family_id: familyId, kid_id: null, status: 'done', before_seq: null, limit: 50 })
      .then((r) => { if (alive) { setItems(r.orders); setNext(r.next_before_seq); } })
      .catch(() => { if (alive) setItems([]); });
    return () => { alive = false; };
  }, [familyId, versions.invest]);

  const more = async () => {
    if (next == null) return;
    const r = await rpc('orders', { family_id: familyId, kid_id: null, status: 'done', before_seq: next, limit: 50 });
    setItems((cur) => [...(cur ?? []), ...r.orders]);
    setNext(r.next_before_seq);
  };
  return { items, hasMore: next != null, more };
}

const LG = '(min-width: 1024px)';
const subscribeLg = (cb) => {
  const m = window.matchMedia(LG);
  m.addEventListener('change', cb);
  return () => m.removeEventListener('change', cb);
};
export const useIsDesktop = () => useSyncExternalStore(subscribeLg, () => window.matchMedia(LG).matches);
