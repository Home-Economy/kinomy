// /invest. Kids get the trading desk (or MobileInvest below lg); parents get
// the leaderboard and each kid's portfolio and controls.
import { useEffect, useRef, useState } from 'react';
import { Card, ErrorText, Modal, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import KidInvesting from '../kids/KidInvesting.jsx';
import DealClosed, { DealToast } from './DealClosed.jsx';
import DeskLayout, { LayoutPicker } from './DeskLayout.jsx';
import Leaderboard from './Leaderboard.jsx';
import MobileInvest from './MobileInvest.jsx';
import OrderPanel from './OrderPanel.jsx';
import OrdersTable from './OrdersTable.jsx';
import PortfolioHeader from './PortfolioHeader.jsx';
import PositionsTable from './PositionsTable.jsx';
import SimpleInvest from './SimpleInvest.jsx';
import ModeSwitch from './ModeSwitch.jsx';
import { useInvestMode } from './mode.js';
import { isInterval } from './chart/intervals.js';
import { isChartType } from './chart/chartTypes.js';
import { useClosedDeals } from './useClosedDeals.js';
import Watchlist from './Watchlist.jsx';
import { useInvest, useIsDesktop, useOrderHistory } from './useInvest.js';

export default function InvestPage() {
  const { isParent } = useFamily();
  return isParent ? <ParentInvest /> : <KidInvest />;
}

function ParentInvest() {
  const [kid, setKid] = useState(null);
  return (
    <div className="flex flex-col gap-5">
      <h1 className="display text-[34px]">Investing</h1>
      <Card>
        <h2 className="section-label mb-2">Leaderboard</h2>
        <Leaderboard onSelect={(e) => setKid(e)} />
        <p className="mt-3 text-[13px] text-muted">Tap a kid to see their portfolio and set their trading controls.</p>
      </Card>
      {kid && (
        <Modal open wide onClose={() => setKid(null)} title={kid.display_name}>
          <KidInvesting kid={kid} />
        </Modal>
      )}
    </div>
  );
}

const CRYPTO_DEFAULTS = ['BTC-USD', 'ETH-USD', 'SOL-USD', 'DOGE-USD'];
const STOCK_DEFAULTS = ['AAPL', 'BTC-USD', 'NVDA', 'SPY'];
const DEFAULT_IND = ['volume'];

function defaultLayout(watchlist, status) {
  const base = status?.stocks_enabled ? STOCK_DEFAULTS : CRYPTO_DEFAULTS;
  const symbols = [...new Set([...watchlist.map((w) => w.symbol), ...base])].slice(0, 4);
  return { count: 1, focused: 0, panels: symbols.map((symbol) => ({ symbol, range: '1D', interval: null, chartType: 'candles', indicators: DEFAULT_IND })) };
}

/** A saved layout, if it looks right. */
function validLayout(l) {
  if (!l || ![1, 2, 4].includes(l.count) || !Array.isArray(l.panels) || l.panels.length !== 4) return null;
  const panels = l.panels.map((p) => ({
    symbol: typeof p?.symbol === 'string' && /^[A-Z0-9.-]{1,20}$/.test(p.symbol) ? p.symbol : null,
    range: typeof p?.range === 'string' ? p.range : '1D',
    interval: isInterval(p?.interval) ? p.interval : null,
    chartType: isChartType(p?.chartType) ? p.chartType : 'candles',
    indicators: Array.isArray(p?.indicators) ? p.indicators.filter((x) => typeof x === 'string').slice(0, 8) : DEFAULT_IND,
  }));
  if (panels.some((p) => !p.symbol)) return null;
  return { count: l.count, focused: Math.min(Math.max(Number(l.focused) || 0, 0), l.count - 1), panels };
}

function KidInvest() {
  const { familyId } = useFamily();
  const data = useInvest();
  const desktop = useIsDesktop();
  const [layout, setLayout] = useState(null);
  const loadedRef = useRef(false);
  const saveTimer = useRef(null);
  const { run, error: actionError } = useAction();
  const [cancelingId, setCancelingId] = useState(null);
  const mode = useInvestMode();
  const [deal, nextDeal] = useClosedDeals(true);

  // The saved desk layout, once the watchlist and status are in.
  const ready = Boolean(data.portfolio);
  useEffect(() => {
    if (!ready || loadedRef.current) return;
    loadedRef.current = true;
    rpc('desk_layout', {})
      .then((r) => setLayout(validLayout(r.layout) ?? defaultLayout(data.watchlist, data.status)))
      .catch(() => setLayout(defaultLayout(data.watchlist, data.status)));
  }, [ready, data.watchlist, data.status]);

  const update = (fn) => setLayout((cur) => {
    const next = fn(cur);
    clearTimeout(saveTimer.current);
    saveTimer.current = setTimeout(() => rpc('save_desk_layout', { layout: next }).catch(() => {}), 1000);
    return next;
  });
  useEffect(() => () => clearTimeout(saveTimer.current), []);

  const focusedSymbol = layout?.panels[layout.focused]?.symbol;
  const setSymbol = (symbol) => update((l) => ({
    ...l, panels: l.panels.map((p, i) => (i === l.focused ? { ...p, symbol } : p)),
  }));

  const cancel = (o) => run(async () => {
    setCancelingId(o.id);
    try {
      await rpc('cancel_order', { family_id: familyId, order_id: o.id });
      await data.reload();
    } finally {
      setCancelingId(null);
    }
  });

  if (!data.portfolio || !layout) {
    return (
      <div className="grid place-items-center py-24">
        {data.error ? <ErrorText error={data.error} /> : <Spinner />}
      </div>
    );
  }

  if (mode === 'simple') {
    return (
      <>
        <SimpleInvest familyId={familyId} data={data} symbol={focusedSymbol} onSymbol={setSymbol} dealOpen={Boolean(deal)} />
        {deal && <DealClosed key={deal.id} order={deal} onDone={nextDeal} />}
      </>
    );
  }

  const celebration = deal && <DealToast key={deal.id} order={deal} onDone={nextDeal} />;
  const modeSwitch = <ModeSwitch mode="advanced" />;

  if (!desktop) {
    return (
      <>
        <ErrorText error={actionError} />
        <MobileInvest familyId={familyId} data={data} symbol={focusedSymbol} onSymbol={setSymbol}
          onCancel={cancel} cancelingId={cancelingId} headerActions={modeSwitch} />
        {celebration}
      </>
    );
  }

  return (
    <div className="flex flex-col gap-3">
      {celebration}
      <PortfolioHeader familyId={familyId} portfolio={data.portfolio} status={data.status} actions={modeSwitch} />
      <div className="grid h-[calc(100dvh-170px)] min-h-[520px] grid-cols-[240px_minmax(0,1fr)_320px] gap-3">
        <div className="flex min-h-0 flex-col rounded-tile bg-surface ring-1 ring-inset ring-edge p-3">
          <p className="section-label mb-2">Watchlist</p>
          <Watchlist familyId={familyId} items={data.watchlist} onChange={data.setWatchlist}
            selected={focusedSymbol} onSelect={setSymbol} />
        </div>
        <div className="flex min-h-0 flex-col gap-2">
          <div className="flex items-center justify-end">
            <LayoutPicker count={layout.count}
              onChange={(count) => update((l) => ({ ...l, count, focused: Math.min(l.focused, count - 1) }))} />
          </div>
          <div className="min-h-0 flex-1">
            <DeskLayout familyId={familyId} panels={layout.panels.slice(0, layout.count)} focused={layout.focused}
              onFocus={(i) => { if (i !== layout.focused) update((l) => ({ ...l, focused: i })); }}
              onPanelChange={(i, changes) => update((l) => ({
                ...l, panels: l.panels.map((p, j) => (j === i ? { ...p, ...changes } : p)),
              }))} />
          </div>
        </div>
        <div className="min-h-0 overflow-y-auto rounded-tile bg-surface ring-1 ring-inset ring-edge p-4">
          <OrderPanel familyId={familyId} symbol={focusedSymbol} portfolio={data.portfolio} onPlaced={() => data.reload()} />
        </div>
      </div>
      <ErrorText error={actionError} />
      <BottomTabs familyId={familyId} data={data} onSymbol={setSymbol} onCancel={cancel} cancelingId={cancelingId} />
    </div>
  );
}

const TABS = [['positions', 'Positions'], ['orders', 'Orders'], ['history', 'History'], ['leaderboard', 'Leaderboard']];

function BottomTabs({ familyId, data, onSymbol, onCancel, cancelingId }) {
  const [tab, setTab] = useState('positions');
  return (
    <div className="rounded-tile bg-surface ring-1 ring-inset ring-edge p-4">
      <div className="mb-3 flex gap-1 border-b border-divider" role="tablist">
        {TABS.map(([id, label]) => (
          <button key={id} type="button" role="tab" aria-selected={tab === id} onClick={() => setTab(id)}
            className={`-mb-px border-b-2 px-3 py-2 text-[14px] font-semibold ${tab === id ? 'border-accent text-ink' : 'border-transparent text-muted hover:text-ink'}`}>
            {label}{id === 'orders' && data.openOrders.length ? ` (${data.openOrders.length})` : ''}
          </button>
        ))}
      </div>
      {tab === 'positions' && <PositionsTable familyId={familyId} positions={data.portfolio.positions} onSelect={onSymbol} />}
      {tab === 'orders' && <OrdersTable orders={data.openOrders} onCancel={onCancel} cancelingId={cancelingId} />}
      {tab === 'history' && <History />}
      {tab === 'leaderboard' && <Leaderboard />}
    </div>
  );
}

function History() {
  const { items, hasMore, more } = useOrderHistory();
  if (!items) return <div className="grid place-items-center py-6"><Spinner /></div>;
  return (
    <>
      <OrdersTable orders={items} />
      {hasMore && (
        <button type="button" onClick={more} className="mt-2 w-full py-2 text-[14px] font-semibold text-accent-text">Load more</button>
      )}
    </>
  );
}
