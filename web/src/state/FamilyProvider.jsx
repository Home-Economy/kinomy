// App-wide state for the signed-in user: their families, the selected one,
// and what the home screen shows. Everything here is read from the server;
// a realtime event for the selected family triggers a refetch.
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useClerk } from '@clerk/react';
import { getToken, rpc } from '../lib/api.js';
import { connectRealtime } from '../lib/realtime.js';

const FamilyContext = createContext(null);
const FAMILY_KEY = 'kinomy.selectedFamilyId';
const PAGE = 30;

export function FamilyProvider({ children }) {
  const clerk = useClerk();
  const [phase, setPhase] = useState('loading'); // loading | needsFamily | needsPin | ready | failed
  const [failure, setFailure] = useState(null);
  const [me, setMe] = useState(null);
  const [familyId, setFamilyId] = useState(() => localStorage.getItem(FAMILY_KEY));
  const [home, setHome] = useState(null);
  const [activity, setActivity] = useState([]);
  const [activityHasMore, setActivityHasMore] = useState(false);
  const [version, setVersion] = useState(0); // bumps on every realtime event, so pages can refetch
  const realtime = useRef(null);
  const familyRef = useRef(familyId);

  const memberships = useMemo(() => me?.memberships ?? [], [me]);
  const current = memberships.find((m) => m.family_id === familyId) ?? null;

  const select = useCallback((id) => {
    setFamilyId(id);
    familyRef.current = id;
    if (id) localStorage.setItem(FAMILY_KEY, id);
    else localStorage.removeItem(FAMILY_KEY);
  }, []);

  const loadHome = useCallback(async (id = familyRef.current) => {
    if (!id) return;
    const [h, page] = await Promise.all([
      rpc('home', { family_id: id }),
      rpc('activity', { family_id: id, limit: PAGE }),
    ]);
    if (familyRef.current !== id) return; // switched away meanwhile
    setHome(h);
    setActivity(page.items);
    setActivityHasMore(page.items.length === PAGE);
  }, []);

  const enter = useCallback(async (meResult, id) => {
    const m = meResult.memberships.find((x) => x.family_id === id);
    if (!m) return setPhase('needsFamily');
    if (!m.has_pin) return setPhase('needsPin');
    await loadHome(id);
    setPhase('ready');
  }, [loadHome]);

  // Loads the user's families and enters one (preferably preferId).
  const start = useCallback(async (preferId) => {
    try {
      const result = await rpc('me');
      setMe(result);
      const wanted = preferId ?? familyRef.current;
      const id = result.memberships.some((m) => m.family_id === wanted) ? wanted : result.memberships[0]?.family_id ?? null;
      select(id);
      realtime.current?.refresh();
      await enter(result, id);
    } catch (err) {
      setFailure(err);
      setPhase('failed');
    }
  }, [enter, select]);

  const bootstrap = useCallback((preferId) => {
    setPhase('loading');
    setFailure(null);
    return start(preferId);
  }, [start]);

  useEffect(() => {
    // start() only sets state after awaiting the server, not synchronously.
    start(); // eslint-disable-line react-hooks/set-state-in-effect
    realtime.current = connectRealtime(getToken, (event) => {
      if (event.family_id === familyRef.current) {
        setVersion((v) => v + 1);
        loadHome().catch(() => {});
      }
    });
    return () => realtime.current?.close();
  }, [start, loadHome]);

  const value = useMemo(() => ({
    phase, failure, me, memberships, current, familyId, home, activity, activityHasMore, version,
    isParent: current?.role === 'parent',
    refresh: () => loadHome().catch(() => {}),
    bootstrap,
    async switchFamily(id) {
      if (id === familyRef.current) return;
      select(id);
      setHome(null);
      setActivity([]);
      setPhase('loading');
      try { await enter(me, id); } catch (err) { setFailure(err); setPhase('failed'); }
    },
    /** After creating or joining a family. */
    didJoin: (id) => bootstrap(id),
    async didSetPin() {
      const result = await rpc('me');
      setMe(result);
      await enter(result, familyRef.current);
    },
    async loadMoreActivity() {
      const last = activity.at(-1);
      if (!activityHasMore || !last) return;
      const id = familyRef.current;
      const page = await rpc('activity', { family_id: id, before_seq: last.seq, limit: PAGE });
      if (familyRef.current !== id) return;
      setActivity((a) => [...a, ...page.items]);
      setActivityHasMore(page.items.length === PAGE);
    },
    async signOut() {
      realtime.current?.close();
      localStorage.removeItem(FAMILY_KEY);
      await clerk.signOut();
    },
  }), [phase, failure, me, memberships, current, familyId, home, activity, activityHasMore, version,
    loadHome, bootstrap, select, enter, clerk]);

  return <FamilyContext.Provider value={value}>{children}</FamilyContext.Provider>;
}

// eslint-disable-next-line react-refresh/only-export-components
export const useFamily = () => useContext(FamilyContext);
