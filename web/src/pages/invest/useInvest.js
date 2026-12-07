// Data for the trading pages: portfolio, market status, watchlist and orders,
// refetched on realtime events (fills, cancels) for the family.
import { useCallback, useEffect, useState, useSyncExternalStore } from 'react';
import { rpc } from '../../lib/api.js';
import { seedQuote } from '../../lib/market.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

export function useInvest() {
  const { familyId, version } = useFamily();
  const [portfolio, setPortfolio] = useState(null);
  const [status, setStatus] = useState(null);
  const [watchlist, setWatchlist] = useState([]);
  const [openOrders, setOpenOrders] = useState([]);
  const [error, setError] = useState(null);
  const [reloadKey, setReloadKey] = useState(0);

  const reload = useCallback(async () => {
    try {
      const [p, s, w, o] = await Promise.all([
        rpc('portfolio', { family_id: familyId }),
        rpc('market_status', { family_id: familyId }),
        rpc('watchlist', { family_id: familyId }),
        rpc('orders', { family_id: familyId, kid_id: null, status: 'open', before_seq: null, limit: 100 }),
      ]);
      p.positions.forEach(seedQuote);
      w.items.forEach(seedQuote);
      setPortfolio(p);
      setStatus(s);
      setWatchlist(w.items);
      setOpenOrders(o.orders);
      setError(null);
      setReloadKey((k) => k + 1);
    } catch (err) {
      setError(err);
    }
  }, [familyId]);

  // reload() sets state only after awaiting the server.
  useEffect(() => { reload(); }, [reload, version]); // eslint-disable-line react-hooks/set-state-in-effect

  return { portfolio, status, watchlist, setWatchlist, openOrders, error, reload, reloadKey };
}

/** Finished orders, newest first, a page at a time. */
export function useOrderHistory() {
  const { familyId, version } = useFamily();
  const [items, setItems] = useState(null);
  const [next, setNext] = useState(null);

  useEffect(() => {
    let alive = true;
    rpc('orders', { family_id: familyId, kid_id: null, status: 'done', before_seq: null, limit: 50 })
      .then((r) => { if (alive) { setItems(r.orders); setNext(r.next_before_seq); } })
      .catch(() => { if (alive) setItems([]); });
    return () => { alive = false; };
  }, [familyId, version]);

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
