// A parent's view of one kid's investing: controls (trading, shorting, cap),
// the portfolio and orders, with Cancel on open orders.
import { useCallback, useEffect, useState } from 'react';
import { ErrorText, Spinner, Toggle } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { seedQuote, tone } from '../../lib/market.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import PositionsTable from '../invest/PositionsTable.jsx';
import OrdersTable from '../invest/OrdersTable.jsx';

export default function KidInvesting({ kid }) {
  const { familyId, version } = useFamily();
  const [data, setData] = useState(null);
  const [loadError, setLoadError] = useState(null);
  const [cap, setCap] = useState(null);
  const { run, busy, error } = useAction();
  const [cancelingId, setCancelingId] = useState(null);

  const load = useCallback(async () => {
    try {
      const d = await rpc('kid_portfolio', { family_id: familyId, kid_id: kid.membership_id });
      d.positions.forEach(seedQuote);
      setData(d);
      setCap((c) => c ?? d.controls.investing_cap_pct);
      setLoadError(null);
    } catch (err) {
      setLoadError(err);
    }
  }, [familyId, kid.membership_id]);

  // Reload on realtime events (fills, cancels) for this family.
  // load() only sets state after awaiting the server.
  useEffect(() => { load(); }, [load, version]); // eslint-disable-line react-hooks/set-state-in-effect

  const setControls = (changes) => run(async () => {
    const r = await rpc('set_trading_controls', {
      family_id: familyId, kid_id: kid.membership_id,
      trading_enabled: null, shorting_enabled: null, investing_cap_pct: null, ...changes,
    });
    setData((d) => d && { ...d, controls: { ...d.controls, ...r.controls } });
    if (changes.trading_enabled === false) await load();
  });

  const cancel = (o) => run(async () => {
    setCancelingId(o.id);
    try {
      await rpc('cancel_order', { family_id: familyId, order_id: o.id });
      await load();
    } finally {
      setCancelingId(null);
    }
  });

  if (!data) {
    return (
      <section className="flex flex-col gap-3">
        <h3 className="section-label">Investing</h3>
        {loadError ? <ErrorText error={loadError} /> : <div className="grid place-items-center py-6"><Spinner /></div>}
      </section>
    );
  }

  const c = data.controls;
  const open = data.orders.filter((o) => o.status === 'open');
  const done = data.orders.filter((o) => o.status !== 'open').slice(0, 10);

  return (
    <section className="flex flex-col gap-3">
      <h3 className="section-label">Investing</h3>
      <div className="grid grid-cols-3 gap-2 text-center">
        <Stat label="Invested value" value={formatMoney(data.value_cents)} />
        <Stat label="Today" value={signedMoney(data.day_change_cents)} className={tone(data.day_change_cents)} />
        <Stat label="Buying power" value={formatMoney(data.buying_power_cents)} />
      </div>

      <div className="rounded-field bg-surface-2 px-4 py-2">
        <Toggle label="Trading" checked={c.trading_enabled} disabled={busy}
          onChange={(v) => setControls({ trading_enabled: v })} />
        <p className="pb-2 text-[13px] text-muted">Off cancels open buys. {kid.display_name} can still sell what they own.</p>
        <Toggle label="Shorting" checked={c.shorting_enabled} disabled={busy}
          onChange={(v) => setControls({ shorting_enabled: v })} />
        <p className="pb-2 text-[13px] text-muted">Betting a stock goes down. Losses are capped at the margin they put up.</p>
        <label className="flex flex-col gap-2 py-2">
          <span className="flex items-center justify-between text-[16px] font-medium">
            Investing limit <span className="tabular-nums text-accent-text">{cap}%</span>
          </span>
          <input type="range" min="0" max="100" step="5" value={cap ?? 0} disabled={busy}
            onChange={(e) => setCap(Number(e.target.value))}
            onPointerUp={() => cap !== c.investing_cap_pct && setControls({ investing_cap_pct: cap })}
            onKeyUp={() => cap !== c.investing_cap_pct && setControls({ investing_cap_pct: cap })}
            className="accent-accent" aria-label="Investing limit percent" />
          <span className="text-[13px] text-muted">
            Of all their money. Now {formatMoney(data.invested_cents)} of {formatMoney(data.cap_cents)}.
          </span>
        </label>
      </div>
      <ErrorText error={error} />

      <div className="rounded-field bg-surface-2/50 px-4 py-2">
        <PositionsTable familyId={familyId} positions={data.positions} compact />
      </div>
      {open.length > 0 && (
        <div className="rounded-field bg-surface-2/50 px-4 py-1">
          <p className="section-label pt-2">Open orders</p>
          <OrdersTable orders={open} onCancel={cancel} cancelingId={cancelingId} />
        </div>
      )}
      {done.length > 0 && (
        <div className="rounded-field bg-surface-2/50 px-4 py-1">
          <p className="section-label pt-2">Recent trades</p>
          <OrdersTable orders={done} />
        </div>
      )}
    </section>
  );
}

function Stat({ label, value, className = '' }) {
  return (
    <div className="rounded-field bg-surface-2 px-2 py-3">
      <p className="text-[12px] text-muted">{label}</p>
      <p className={`text-[16px] font-semibold tabular-nums ${className}`}>{value}</p>
    </div>
  );
}
