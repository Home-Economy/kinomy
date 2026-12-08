// App-wide state for the signed-in user: their families, the selected one,
// and what the home screen shows. Hydrates from a per-user local snapshot for
// instant warm starts, fetches me+home+activity in a single batched round trip,
// and scopes/coalesces realtime events so pages only refetch when relevant.
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useAuth, useClerk } from '@clerk/react';
import { clearPhotoCache, getToken, rpc, rpcBatch, rpcBatchSettled } from '../lib/api.js';
import { clearScreenCaches } from '../lib/cache.js';
import { clearBarsCache } from '../lib/market.js';
import { connectRealtime } from '../lib/realtime.js';

const FamilyContext = createContext(null);
const FAMILY_KEY = 'kinomy.selectedFamilyId';
const SNAPSHOT_PREFIX = 'kinomy.snapshot.v1:';
const SNAPSHOT_MAX_AGE_MS = 24 * 60 * 60 * 1000;
const REALTIME_COALESCE_MS = 150;
const PAGE = 30;

function snapshotKey(userId) {
  return userId ? `${SNAPSHOT_PREFIX}${userId}` : null;
}

function readSnapshot(userId, preferredFamilyId) {
  const key = snapshotKey(userId);
  if (!key) return null;
  try {
    const raw = localStorage.getItem(key);
    if (!raw) return null;
    const snap = JSON.parse(raw);
    if (!snap || typeof snap !== 'object') return null;
    if (!snap.savedAt || Date.now() - snap.savedAt > SNAPSHOT_MAX_AGE_MS) return null;
    if (!snap.me?.memberships?.length || !snap.home || !snap.familyId) return null;
    if (preferredFamilyId && snap.familyId !== preferredFamilyId) return null;
    const m = snap.me.memberships.find((x) => x.family_id === snap.familyId);
    if (!m || !m.has_pin) return null;
    return snap;
  } catch {
    return null;
  }
}

function writeSnapshot(userId, data) {
  const key = snapshotKey(userId);
  if (!key) return;
  try {
    localStorage.setItem(key, JSON.stringify({ ...data, savedAt: Date.now() }));
  } catch { /* storage quota or private mode */ }
}

function clearSnapshots(userId) {
  const key = snapshotKey(userId);
  try {
    if (key) localStorage.removeItem(key);
    for (let i = localStorage.length - 1; i >= 0; i--) {
      const k = localStorage.key(i);
      if (k?.startsWith(SNAPSHOT_PREFIX)) localStorage.removeItem(k);
    }
  } catch { /* ignore */ }
}

export function FamilyProvider({ children }) {
  const clerk = useClerk();
  const { userId } = useAuth();
  const initialFamilyId = useMemo(() => {
    try { return localStorage.getItem(FAMILY_KEY); } catch { return null; }
  }, []);
  const initialSnap = useMemo(() => readSnapshot(userId, initialFamilyId), [userId, initialFamilyId]);

  const [phase, setPhase] = useState(() => (initialSnap ? 'ready' : 'loading')); // loading | needsFamily | needsPin | ready | failed
  const [failure, setFailure] = useState(null);
  const [me, setMe] = useState(() => initialSnap?.me ?? null);
  const [familyId, setFamilyId] = useState(() => initialSnap?.familyId ?? initialFamilyId);
  const [home, setHome] = useState(() => initialSnap?.home ?? null);
  const [activity, setActivity] = useState(() => initialSnap?.activity ?? []);
  const [activityHasMore, setActivityHasMore] = useState(() => initialSnap?.activityHasMore ?? false);
  const [versions, setVersions] = useState({ any: 0, home: 0, store: 0, invest: 0, notifications: 0 });
  const realtime = useRef(null);
  const familyRef = useRef(familyId);
  const meRef = useRef(me);
  const homeRef = useRef(home);
  const activityRef = useRef(activity);
  const activityMoreRef = useRef(activityHasMore);

  useEffect(() => { meRef.current = me; }, [me]);
  useEffect(() => { homeRef.current = home; }, [home]);
  useEffect(() => { activityRef.current = activity; activityMoreRef.current = activityHasMore; }, [activity, activityHasMore]);

  const memberships = useMemo(() => me?.memberships ?? [], [me]);
  const current = memberships.find((m) => m.family_id === familyId) ?? null;

  const select = useCallback((id) => {
    setFamilyId(id);
    familyRef.current = id;
    try {
      if (id) localStorage.setItem(FAMILY_KEY, id);
      else localStorage.removeItem(FAMILY_KEY);
    } catch { /* ignore */ }
  }, []);

  const persistHome = useCallback((meData, id, h, items, hasMore) => {
    if (!userId || !meData || !id || !h) return;
    writeSnapshot(userId, { me: meData, familyId: id, home: h, activity: items, activityHasMore: hasMore });
  }, [userId]);

  const loadHome = useCallback(async (id = familyRef.current, { includeActivity = true } = {}) => {
    if (!id) return;
    if (includeActivity) {
      const [h, page] = await rpcBatch([
        { fn: 'home', args: { family_id: id } },
        { fn: 'activity', args: { family_id: id, limit: PAGE } },
      ]);
      if (familyRef.current !== id) return; // switched away meanwhile
      const hasMore = page.items.length === PAGE;
      setHome(h);
      setActivity(page.items);
      setActivityHasMore(hasMore);
      persistHome(meRef.current, id, h, page.items, hasMore);
    } else {
      const h = await rpc('home', { family_id: id });
      if (familyRef.current !== id) return;
      setHome(h);
      persistHome(meRef.current, id, h, activityRef.current, activityMoreRef.current);
    }
  }, [persistHome]);

  const enter = useCallback(async (meResult, id) => {
    const m = meResult.memberships.find((x) => x.family_id === id);
    if (!m) return setPhase('needsFamily');
    if (!m.has_pin) return setPhase('needsPin');
    await loadHome(id);
    setPhase('ready');
  }, [loadHome]);

  // Loads the user's families and enters one (preferably preferId).
  // When a familyId is already known, speculatively batches me + home + activity
  // in a single HTTP request and single DB transaction (1 RTT instead of 2).
  const start = useCallback(async (preferId) => {
    try {
      const speculativeId = preferId ?? familyRef.current;
      if (speculativeId) {
        const [meRes, homeRes, actRes] = await rpcBatchSettled([
          { fn: 'me' },
          { fn: 'home', args: { family_id: speculativeId } },
          { fn: 'activity', args: { family_id: speculativeId, limit: PAGE } },
        ]);
        if (!meRes.ok) throw meRes.error;
        const result = meRes.data;
        setMe(result);
        meRef.current = result;
        const m = result.memberships.find((x) => x.family_id === speculativeId);
        if (m) {
          select(speculativeId);
          realtime.current?.refresh();
          if (!m.has_pin) return setPhase('needsPin');
          if (homeRes.ok && actRes.ok) {
            const hasMore = actRes.data.items.length === PAGE;
            setHome(homeRes.data);
            setActivity(actRes.data.items);
            setActivityHasMore(hasMore);
            setPhase('ready');
            persistHome(result, speculativeId, homeRes.data, actRes.data.items, hasMore);
            return;
          }
          await loadHome(speculativeId);
          setPhase('ready');
          return;
        }
        const fallbackId = result.memberships[0]?.family_id ?? null;
        select(fallbackId);
        realtime.current?.refresh();
        await enter(result, fallbackId);
        return;
      }

      const result = await rpc('me');
      setMe(result);
      meRef.current = result;
      const id = result.memberships[0]?.family_id ?? null;
      select(id);
      realtime.current?.refresh();
      await enter(result, id);
    } catch (err) {
      // Keep showing cached data if a background revalidation fails;
      // if nothing has rendered yet, surface the failure screen.
      if (!homeRef.current) {
        setFailure(err);
        setPhase('failed');
      }
    }
  }, [enter, select, loadHome, persistHome]);

  const bootstrap = useCallback((preferId) => {
    setPhase('loading');
    setFailure(null);
    return start(preferId);
  }, [start]);

  useEffect(() => {
    // start() only sets state after awaiting the server, not synchronously.
    start();

    let pendingTimer = null;
    const pendingTypes = new Set();

    function flushEvents() {
      pendingTimer = null;
      const types = new Set(pendingTypes);
      pendingTypes.clear();
      if (!types.size) return;

      const hasTx = types.has('transaction');
      const hasOrder = types.has('order');
      const hasSale = types.has('store_sale');
      const hasItem = types.has('store_item');
      const hasNotif = types.has('notification');
      const hasOther = [...types].some((t) => !['transaction', 'order', 'store_sale', 'store_item', 'notification'].includes(t));

      setVersions((v) => ({
        any: v.any + 1,
        home: v.home + (hasTx || hasOrder || hasSale || hasNotif || hasOther ? 1 : 0),
        store: v.store + (hasTx || hasSale || hasItem || hasOther ? 1 : 0),
        invest: v.invest + (hasTx || hasOrder || hasOther ? 1 : 0),
        notifications: v.notifications + (hasNotif || hasOther ? 1 : 0),
      }));

      if (hasTx || hasOrder || hasSale || hasOther) {
        loadHome(familyRef.current, { includeActivity: true }).catch(() => {});
      } else if (hasNotif) {
        loadHome(familyRef.current, { includeActivity: false }).catch(() => {});
      }
    }

    realtime.current = connectRealtime(getToken, (event) => {
      if (event.family_id === familyRef.current) {
        pendingTypes.add(event.type || 'other');
        if (!pendingTimer) {
          pendingTimer = setTimeout(flushEvents, REALTIME_COALESCE_MS);
        }
      }
    });
    return () => {
      if (pendingTimer) clearTimeout(pendingTimer);
      realtime.current?.close();
    };
  }, [start, loadHome]);

  const value = useMemo(() => ({
    phase, failure, me, memberships, current, familyId, home, activity, activityHasMore,
    version: versions.any,
    versions,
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
      meRef.current = result;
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
      try { localStorage.removeItem(FAMILY_KEY); } catch { /* ignore */ }
      clearSnapshots(userId);
      clearScreenCaches();
      clearPhotoCache();
      clearBarsCache();
      await clerk.signOut();
    },
  }), [phase, failure, me, memberships, current, familyId, home, activity, activityHasMore, versions,
    loadHome, bootstrap, select, enter, clerk, userId]);

  return <FamilyContext.Provider value={value}>{children}</FamilyContext.Provider>;
}

// eslint-disable-next-line react-refresh/only-export-components
export const useFamily = () => useContext(FamilyContext);
