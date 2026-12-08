// /invest. Kids get Simple mode (balance, one chart, Buy/Sell) or Advanced
// mode, the trading desk (MobileInvest below lg); parents get the
// leaderboard and each kid's portfolio and controls.
import { useEffect, useRef, useState } from 'react';
import { X } from 'lucide-react';
import { Card, ErrorText, Modal, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import KidInvesting from '../kids/KidInvesting.jsx';
import DealClosed, { DealToast } from './DealClosed.jsx';
import DeskLayout, { LayoutPicker } from './DeskLayout.jsx';
import Leaderboard from './Leaderboard.jsx';
import MobileInvest from './MobileInvest.jsx';
import OrderTicket from './ticket/OrderTicket.jsx';
import OrdersTable from './OrdersTable.jsx';
import PortfolioHeader from './PortfolioHeader.jsx';
import PositionsTable from './PositionsTable.jsx';
import ModeSwitch from './ModeSwitch.jsx';
import SimpleInvest from './SimpleInvest.jsx';
import { isChartType } from './chart/chartTypes.js';
import { isInterval } from './chart/intervals.js';
import { useInvestMode } from './mode.js';
import { useClosedDeals } from './useClosedDeals.js';
import { TradeAuthProvider } from './TradeAuth.jsx';
import Watchlist from './Watchlist.jsx';
import { useInvest, useIsDesktop, useOrderHistory } from './useInvest.js';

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
  const [layout, setLayout] = useState(null);
  const loadedFamilyRef = useRef(null);
  const dirtyRef = useRef(false);
  const { run, error: actionError } = useAction();
  const [cancelingId, setCancelingId] = useState(null);
  const [tradeError, setTradeError] = useState(null);
  const mode = useInvestMode();
  const [deal, nextDeal] = useClosedDeals(true);

  // The saved desk layout, once the watchlist and status are in (reloaded on family switch).
  const ready = Boolean(data.portfolio && data.status);
  useEffect(() => {
    if (!ready || loadedFamilyRef.current === familyId) return;
    let alive = true;
    // Mark the family loaded only once a layout lands: if the invest data
    // refreshes first, this run is dropped and the next one fetches again.
    const apply = (l) => {
      if (!alive) return;
      loadedFamilyRef.current = familyId;
      dirtyRef.current = false;
      setLayout(l);
    };
    rpc('desk_layout', {})
      .then((r) => apply(validLayout(r.layout, data.status, data.portfolio.positions) ?? defaultLayout(data.watchlist, data.status)))
      .catch(() => apply(defaultLayout(data.watchlist, data.status)));
    return () => { alive = false; };
  }, [ready, familyId, data.watchlist, data.status, data.portfolio]);

  // Persist user layout changes outside the state updater (StrictMode-safe).
  useEffect(() => {
    if (!layout || !dirtyRef.current) return undefined;
    const timer = setTimeout(() => {
      rpc('save_desk_layout', { layout }).catch(() => {});
    }, 1000);
    return () => clearTimeout(timer);
  }, [layout]);

  const update = (fn) => {
    dirtyRef.current = true;
    setLayout((cur) => (cur ? fn(cur) : cur));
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
      <>
        <SimpleInvest familyId={familyId} data={data} symbol={focusedSymbol} onSymbol={setSymbol} dealOpen={Boolean(deal)} />
        {deal && <DealClosed key={deal.id} order={deal} onDone={nextDeal} />}
      </>
    );
  }

  const celebration = deal && <DealToast key={deal.id} order={deal} onDone={nextDeal} />;
  const modeSwitch = <ModeSwitch mode="advanced" />;

  if (!desktop) {
    const focusedPanel = layout.panels[layout.focused];
    return (
      <>
        <ErrorText error={actionError} />
        <MobileInvest familyId={familyId} data={data} symbol={focusedSymbol} onSymbol={setSymbol}
          panel={focusedPanel}
          onPanelChange={(changes) => update((l) => ({
            ...l, panels: l.panels.map((p, j) => (j === l.focused ? { ...p, ...changes } : p)),
          }))}
          onCancel={cancel} cancelingId={cancelingId} headerActions={modeSwitch} />
        {celebration}
      </>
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
            <DeskLayout familyId={familyId} panels={layout.panels.slice(0, layout.count)} focused={layout.focused}
              tradeContext={{ familyId, portfolio: data.portfolio, openOrders: data.openOrders, reload: data.reload, onError: setTradeError }}
              onFocus={(i) => { if (i !== layout.focused) update((l) => ({ ...l, focused: i })); }}
              onPanelChange={(i, changes) => update((l) => ({
                ...l, panels: l.panels.map((p, j) => (j === i ? { ...p, ...changes } : p)),
              }))} />
          </div>
        </div>
        <div className="min-h-0 overflow-y-auto rounded-tile bg-surface ring-1 ring-inset ring-edge p-4">
          <OrderTicket familyId={familyId} symbol={focusedSymbol} portfolio={data.portfolio}
            refreshKey={data.reloadKey} onPlaced={() => { setTradeError(null); data.reload(); }} />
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
