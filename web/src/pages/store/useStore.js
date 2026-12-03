import { useCallback, useEffect, useState } from 'react';
import { rpc } from '../../lib/api.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** The store screen's data; refetched on every realtime event for the family. */
export function useStore() {
  const { familyId, version } = useFamily();
  const [data, setData] = useState(null);
  const [error, setError] = useState(null);

  useEffect(() => {
    let live = true;
    rpc('store', { family_id: familyId }).then(
      (d) => { if (live) { setData(d); setError(null); } },
      (e) => { if (live) setError(e); });
    return () => { live = false; };
  }, [familyId, version]);

  const reload = useCallback(() => rpc('store', { family_id: familyId }).then(setData, setError), [familyId]);
  return { data, error, reload };
}
