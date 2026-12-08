import { useCallback, useEffect, useState } from 'react';
import { rpc } from '../../lib/api.js';
import { getCached, setCached } from '../../lib/cache.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** The store screen's data; renders cached data instantly and refetches on store/tx events. */
export function useStore() {
  const { familyId, versions } = useFamily();
  const cacheKey = familyId ? `store:${familyId}` : null;
  const cached = cacheKey ? getCached(cacheKey) : undefined;
  const [state, setState] = useState(() => (cached ? { familyId, data: cached } : { familyId, data: null }));
  const [error, setError] = useState(null);

  const data = state.familyId === familyId ? state.data : (cached ?? null);

  useEffect(() => {
    let live = true;
    rpc('store', { family_id: familyId }).then(
      (d) => {
        if (cacheKey) setCached(cacheKey, d);
        if (live) { setState({ familyId, data: d }); setError(null); }
      },
      (e) => { if (live) setError(e); });
    return () => { live = false; };
  }, [familyId, cacheKey, versions.store]);

  const reload = useCallback(() => rpc('store', { family_id: familyId }).then((d) => {
    if (cacheKey) setCached(cacheKey, d);
    setState({ familyId, data: d });
    setError(null);
  }, setError), [familyId, cacheKey]);

  return { data, error, reload };
}
