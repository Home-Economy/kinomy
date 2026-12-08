// Spots sells and covers that fill while Advanced mode is open, by comparing
// recent finished orders across realtime refreshes.
import { useEffect, useRef, useState } from 'react';
import { rpc } from '../../lib/api.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** New closing fills since this hook mounted, oldest first, and a way to drop the first. */
export function useClosedDeals(enabled) {
  const { familyId, versions } = useFamily();
  const seen = useRef(null);
  const [queue, setQueue] = useState([]);

  useEffect(() => {
    if (!enabled) { seen.current = null; return undefined; }
    let alive = true;
    rpc('orders', { family_id: familyId, kid_id: null, status: 'done', before_seq: null, limit: 10 })
      .then((r) => {
        if (!alive) return;
        const first = seen.current == null;
        seen.current ??= new Set();
        const fresh = [];
        for (const o of r.orders) {
          if (seen.current.has(o.id)) continue;
          seen.current.add(o.id);
          if (!first && o.status === 'filled' && (o.side === 'sell' || o.side === 'cover') && o.pnl_cents != null) fresh.push(o);
        }
        if (fresh.length) setQueue((q) => [...q, ...fresh.reverse()]);
      })
      .catch(() => {});
    return () => { alive = false; };
  }, [enabled, familyId, versions.invest]);

  return [queue[0] ?? null, () => setQueue((q) => q.slice(1))];
}
