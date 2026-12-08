// /invest. Kids get Simple mode (balance, one chart, Buy/Sell) or Advanced
// mode, the trading desk (MobileInvest below lg); parents get the
// leaderboard and each kid's portfolio and controls.
import { Suspense, lazy, useEffect, useRef, useState } from 'react';
import { Columns2, Grid2x2, Square, X } from 'lucide-react';
import { Card, ErrorText, Modal, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import Leaderboard from './Leaderboard.jsx';
import OrdersTable from './OrdersTable.jsx';
import PortfolioHeader from './PortfolioHeader.jsx';
import PositionsTable from './PositionsTable.jsx';
import ModeSwitch from './ModeSwitch.jsx';
import { isInterval } from './chart/intervals.js';
import { useInvestMode } from './mode.js';
import { useClosedDeals } from './useClosedDeals.js';
import { TradeAuthProvider } from './TradeAuth.jsx';
import Watchlist from './Watchlist.jsx';
import { useInvest, useIsDesktop, useOrderHistory } from './useInvest.js';

const KidInvesting = lazy(() => import('../kids/KidInvesting.jsx'));
const SimpleInvest = lazy(() => import('./SimpleInvest.jsx'));
const DeskLayout = lazy(() => import('./DeskLayout.jsx'));
const MobileInvest = lazy(() => import('./MobileInvest.jsx'));
const OrderTicket = lazy(() => import('./ticket/OrderTicket.jsx'));
const DealClosed = lazy(() => import('./DealClosed.jsx'));
const DealToast = lazy(() => import('./DealClosed.jsx').then((m) => ({ default: m.DealToast })));

const LAYOUTS = [[1, Square], [2, Columns2], [4, Grid2x2]];

function LayoutPicker({ count, onChange }) {
  return (
    <div className="flex gap-0.5 rounded-lg bg-surface p-0.5" role="radiogroup" aria-label="Charts">
      {LAYOUTS.map(([n, Icon]) => (
        <button key={n} type="button" role="radio" aria-checked={count === n} aria-label={`${n} chart${n > 1 ? 's' : ''}`}
          onClick={() => onChange(n)}
          className={`grid size-8 place-items-center rounded-md ${count === n ? 'bg-surface-2 text-ink' : 'text-muted hover:text-ink'}`}>
          <Icon className="size-4" />
        </button>
      ))}
    </div>
  );
}

const ViewSpinner = () => <div className="grid place-items-center py-24"><Spinner /></div>;

export default function InvestPage() {
  const { isParent, familyId } = useFamily();
  if (isParent) return <ParentInvest />;
  return (
    <TradeAuthProvider familyId={familyId}>
      <KidInvest />
    </TradeAuthProvider>
  );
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
          <Suspense fallback={<ViewSpinner />}>
            <KidInvesting kid={kid} />
          </Suspense>
        </Modal>
      )}
    </div>
  );
}

const CHART_TYPE_IDS = new Set(['candles', 'hollow', 'heikin', 'bars', 'line', 'area']);
const isChartType = (v) => CHART_TYPE_IDS.has(v);
const CRYPTO_DEFAULTS = ['BTC-USD', 'ETH-USD', 'SOL-USD', 'DOGE-USD'];
const STOCK_DEFAULTS = ['AAPL', 'BTC-USD', 'NVDA', 'SPY'];
const DEFAULT_IND = ['volume'];

function defaultLayout(watchlist, status) {
  const base = status?.stocks_enabled ? STOCK_DEFAULTS : CRYPTO_DEFAULTS;
  const symbols = [...new Set([...watchlist.map((w) => w.symbol), ...base])].slice(0, 4);
  return { count: 1, focused: 0, panels: symbols.map((symbol) => ({ symbol, range: '1D', interval: null, chartType: 'candles', indicators: DEFAULT_IND })) };
}

/** A saved layout, if it looks right (replacing stock symbols if stocks are off). */
function validLayout(l, status, positions = []) {
  if (!l || ![1, 2, 4].includes(l.count) || !Array.isArray(l.panels) || l.panels.length !== 4) return null;
  const held = new Set(positions.map((p) => p.symbol));
  const stocksOk = status?.stocks_enabled !== false;
  const panels = l.panels.map((p, i) => {
    let symbol = typeof p?.symbol === 'string' && /^[A-Z0-9.-]{1,20}$/.test(p.symbol) ? p.symbol : null;
    if (symbol && !stocksOk && !symbol.includes('-') && !held.has(symbol)) {
      symbol = CRYPTO_DEFAULTS[i % CRYPTO_DEFAULTS.length];
    }
    return {
      symbol,
      range: typeof p?.range === 'string' ? p.range : '1D',
      interval: isInterval(p?.interval) ? p.interval : null,
      chartType: isChartType(p?.chartType) ? p.chartType : 'candles',
      indicators: Array.isArray(p?.indicators) ? p.indicators.filter((x) => typeof x === 'string').slice(0, 8) : DEFAULT_IND,
    };
  });
  if (panels.some((p) => !p.symbol)) return null;
  return { count: l.count, focused: Math.min(Math.max(Number(l.focused) || 0, 0), l.count - 1), panels };
}

function KidInvest() {
  const { familyId } = useFamily();
  const data = useInvest();
  const desktop = useIsDesktop();
  const [userLayout, setUserLayout] = useState(null); // { familyId, layout }
  const dirtyRef = useRef(false);
  const { run, error: actionError } = useAction();
  const [cancelingId, setCancelingId] = useState(null);
  const [tradeError, setTradeError] = useState(null);
  const mode = useInvestMode();
  const [deal, nextDeal] = useClosedDeals(true);

  // Derive the initial layout immediately from the batched invest payload (zero extra RTT!).
  const derivedLayout = data.portfolio && data.status && data.savedLayout !== undefined
    ? (validLayout(data.savedLayout, data.status, data.portfolio.positions) ?? defaultLayout(data.watchlist, data.status))
    : null;
  const layout = userLayout?.familyId === familyId ? userLayout.layout : derivedLayout;

  // Persist user layout changes outside the state updater (StrictMode-safe).
  useEffect(() => {
    if (!userLayout || userLayout.familyId !== familyId || !dirtyRef.current) return undefined;
    const toSave = userLayout.layout;
    const timer = setTimeout(() => {
      rpc('save_desk_layout', { layout: toSave }).catch(() => {});
    }, 1000);
    return () => clearTimeout(timer);
  }, [userLayout, familyId]);

  const update = (fn) => {
    dirtyRef.current = true;
    setUserLayout((cur) => {
      const base = cur?.familyId === familyId ? cur.layout : derivedLayout;
      return base ? { familyId, layout: fn(base) } : cur;
    });
  };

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
      <Suspense fallback={<ViewSpinner />}>
        <SimpleInvest familyId={familyId} data={data} symbol={focusedSymbol} onSymbol={setSymbol} dealOpen={Boolean(deal)} />
        {deal && <DealClosed key={deal.id} order={deal} onDone={nextDeal} />}
      </Suspense>
    );
  }

  const celebration = deal && (
    <Suspense fallback={null}>
      <DealToast key={deal.id} order={deal} onDone={nextDeal} />
    </Suspense>
  );
  const modeSwitch = <ModeSwitch mode="advanced" />;

  if (!desktop) {
    const focusedPanel = layout.panels[layout.focused];
    return (
      <Suspense fallback={<ViewSpinner />}>
        <ErrorText error={actionError} />
        <MobileInvest familyId={familyId} data={data} symbol={focusedSymbol} onSymbol={setSymbol}
          panel={focusedPanel}
          onPanelChange={(changes) => update((l) => ({
            ...l, panels: l.panels.map((p, j) => (j === l.focused ? { ...p, ...changes } : p)),
          }))}
          onCancel={cancel} cancelingId={cancelingId} headerActions={modeSwitch} />
        {celebration}
      </Suspense>
    );
  }

  const bannerError = actionError ?? tradeError;

  return (
    <div className="flex flex-col gap-3">
      {celebration}
      <PortfolioHeader familyId={familyId} portfolio={data.portfolio} status={data.status} actions={modeSwitch} />
      {bannerError && (
        <div className="flex items-center justify-between gap-3 rounded-xl bg-loss/12 px-3.5 py-2.5 ring-1 ring-loss/30">
          <ErrorText error={bannerError} />
          {tradeError && !actionError && (
            <button type="button" aria-label="Dismiss error" onClick={() => setTradeError(null)}
              className="grid size-6 shrink-0 place-items-center rounded-full text-loss/80 hover:bg-loss/15 hover:text-loss">
              <X className="size-3.5" />
            </button>
          )}
        </div>
      )}
      <div className="grid h-[calc(100dvh-180px)] min-h-[540px] max-h-[860px] grid-cols-[196px_minmax(0,1fr)_292px] gap-3 xl:grid-cols-[220px_minmax(0,1fr)_308px] 2xl:grid-cols-[240px_minmax(0,1fr)_320px]">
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
            <Suspense fallback={<div className="grid h-full place-items-center rounded-tile bg-surface ring-1 ring-inset ring-edge"><Spinner /></div>}>
              <DeskLayout familyId={familyId} panels={layout.panels.slice(0, layout.count)} focused={layout.focused}
                tradeContext={{ familyId, portfolio: data.portfolio, openOrders: data.openOrders, reload: data.reload, onError: setTradeError }}
                onFocus={(i) => { if (i !== layout.focused) update((l) => ({ ...l, focused: i })); }}
                onPanelChange={(i, changes) => update((l) => ({
                  ...l, panels: l.panels.map((p, j) => (j === i ? { ...p, ...changes } : p)),
                }))} />
            </Suspense>
          </div>
        </div>
        <div className="min-h-0 overflow-y-auto rounded-tile bg-surface ring-1 ring-inset ring-edge p-4">
          <Suspense fallback={<div className="grid place-items-center py-12"><Spinner /></div>}>
            <OrderTicket familyId={familyId} symbol={focusedSymbol} portfolio={data.portfolio}
              refreshKey={data.reloadKey} onPlaced={() => { setTradeError(null); data.reload(); }} />
          </Suspense>
        </div>
      </div>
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
      {tab === 'orders' && <OrdersTable orders={data.openOrders} onCancel={onCancel} cancelingId={cancelingId} onSelect={onSymbol} />}
      {tab === 'history' && <History onSymbol={onSymbol} />}
      {tab === 'leaderboard' && <Leaderboard />}
    </div>
  );
}

function History({ onSymbol }) {
  const { items, hasMore, more } = useOrderHistory();
  if (!items) return <div className="grid place-items-center py-6"><Spinner /></div>;
  return (
    <>
      <OrdersTable orders={items} onSelect={onSymbol} />
      {hasMore && (
        <button type="button" onClick={more} className="mt-2 w-full py-2 text-[14px] font-semibold text-accent-text">Load more</button>
      )}
    </>
  );
}
