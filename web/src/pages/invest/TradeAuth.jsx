// One PIN unlocks trading for 15 minutes. withAuth(call) runs a trading call
// with the unlock token, asking for the PIN first when there is none (or the
// server says it ran out). The token lives in memory only: a reload locks.
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { Lock, LockOpen } from 'lucide-react';
import { usePin } from '../../components/PinProvider.jsx';
import { rpc } from '../../lib/api.js';

const TradeAuthContext = createContext(null);

export function TradeAuthProvider({ familyId, children }) {
  const askPin = usePin();
  const tokenRef = useRef(null); // { token, expiresAt }
  const [expiresAt, setExpiresAt] = useState(null);

  const clear = useCallback(() => {
    tokenRef.current = null;
    setExpiresAt(null);
  }, []);

  // Forget the token when it runs out, or when the family changes.
  useEffect(() => {
    if (!expiresAt) return undefined;
    const t = setTimeout(clear, Math.max(expiresAt - Date.now(), 0));
    return () => clearTimeout(t);
  }, [expiresAt, clear]);
  useEffect(() => clear, [familyId, clear]);

  const withAuth = useCallback(async (call, {
    title = 'Unlock trading', subtitle = 'Your PIN unlocks trading for 15 minutes.',
  } = {}) => {
    const cur = tokenRef.current;
    if (cur && cur.expiresAt > Date.now()) {
      try {
        return await call({ unlock_token: cur.token });
      } catch (err) {
        if (err?.code !== 'unlock_expired') throw err;
        clear();
      }
    }
    return askPin(async (pin) => {
      const r = await rpc('unlock_trading', { family_id: familyId, pin });
      const next = { token: r.unlock_token, expiresAt: Date.parse(r.expires_at) };
      tokenRef.current = next;
      setExpiresAt(next.expiresAt);
      return call({ unlock_token: next.token });
    }, { title, subtitle });
  }, [askPin, familyId, clear]);

  const lock = useCallback(async () => {
    const cur = tokenRef.current;
    clear();
    if (cur) await rpc('lock_trading', { family_id: familyId, unlock_token: cur.token }).catch(() => {});
  }, [familyId, clear]);

  const value = useMemo(() => ({ expiresAt, withAuth, lock }), [expiresAt, withAuth, lock]);
  return <TradeAuthContext.Provider value={value}>{children}</TradeAuthContext.Provider>;
}

// eslint-disable-next-line react-refresh/only-export-components
export const useTradeAuth = () => useContext(TradeAuthContext);

/** "Unlocked 12:40" with a lock button, or a quiet "Locked". */
export function UnlockChip() {
  const { expiresAt, lock } = useTradeAuth();
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!expiresAt) return undefined;
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, [expiresAt]);

  if (!expiresAt || expiresAt <= now) {
    return (
      <span className="inline-flex items-center gap-1 rounded-full bg-surface-2/70 px-2 py-1 text-[12px] font-semibold text-muted"
        title="You'll enter your PIN on your next trade">
        <Lock className="size-3.5" /> Locked
      </span>
    );
  }
  const left = Math.ceil((expiresAt - now) / 1000);
  const mmss = `${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`;
  return (
    <button type="button" onClick={lock} title="Lock trading now"
      className="group inline-flex items-center gap-1 rounded-full bg-gain/12 px-2 py-1 text-[12px] font-semibold tabular-nums text-gain transition hover:bg-surface-2 hover:text-ink">
      <LockOpen className="size-3.5 group-hover:hidden" />
      <Lock className="hidden size-3.5 group-hover:block" />
      <span className="group-hover:hidden">{mmss}</span>
      <span className="hidden group-hover:inline">Lock now</span>
    </button>
  );
}
