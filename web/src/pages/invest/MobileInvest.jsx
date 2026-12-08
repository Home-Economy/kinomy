// The phone-width Invest view: portfolio, positions, watchlist, one chart, and
// the order ticket in a sheet.
import { useState } from 'react';
import { ArrowLeftRight } from 'lucide-react';
import { Card, Modal, Spinner } from '../../components/ui.jsx';
import ChartPanel from './chart/ChartPanel.jsx';
import OrderTicket from './ticket/OrderTicket.jsx';
import PortfolioHeader from './PortfolioHeader.jsx';
import PositionsTable from './PositionsTable.jsx';
import OrdersTable from './OrdersTable.jsx';
import Watchlist from './Watchlist.jsx';
import Leaderboard from './Leaderboard.jsx';
import AssetDetails from './AssetDetails.jsx';
import { useChartTrade } from './useChartTrade.js';
import { useOrderHistory } from './useInvest.js';

const MOBILE_TABS = [['positions', 'Positions'], ['orders', 'Orders'], ['history', 'History'], ['leaderboard', 'Ranks']];

export default function MobileInvest({ familyId, data, symbol, onSymbol, panel, onPanelChange, onCancel, cancelingId, headerActions = null }) {
  const [trading, setTrading] = useState(false);
  const [tab, setTab] = useState('positions');
  const { portfolio, status, watchlist, setWatchlist, openOrders } = data;
  const trade = useChartTrade({ familyId, symbol, portfolio, openOrders, reload: data.reload, interactive: false });
  return (
    <div className="flex flex-col gap-4">
      <PortfolioHeader familyId={familyId} portfolio={portfolio} status={status} actions={headerActions} />
      <div className="h-[360px]">
        <ChartPanel familyId={familyId} symbol={symbol} showSymbol drawingsEnabled={false} trade={trade}
          range={panel?.range} onRangeChange={onPanelChange ? (range) => onPanelChange({ range }) : undefined}
          interval={panel?.interval ?? null} onIntervalChange={onPanelChange ? (interval) => onPanelChange({ interval }) : undefined}
          chartType={panel?.chartType} onChartTypeChange={onPanelChange ? (chartType) => onPanelChange({ chartType }) : undefined}
          indicators={panel?.indicators} onIndicatorsChange={onPanelChange ? (indicators) => onPanelChange({ indicators }) : undefined} />
      </div>
      <button type="button" onClick={() => setTrading(true)}
        className="flex h-12 items-center justify-center gap-2 rounded-full bg-accent text-[16px] font-semibold text-white hover:bg-accent-hover">
        <ArrowLeftRight className="size-5" /> Trade {symbol}
      </button>
      <Card>
        <AssetDetails familyId={familyId} symbol={symbol} pos={portfolio.positions.find((p) => p.symbol === symbol)} />
      </Card>
      <Card>
        <h2 className="section-label mb-2">Watchlist</h2>
        <Watchlist familyId={familyId} items={watchlist} onChange={setWatchlist} selected={symbol} onSelect={onSymbol} />
      </Card>
      <Card>
        <div className="mb-3 flex gap-1 overflow-x-auto border-b border-divider" role="tablist">
          {MOBILE_TABS.map(([id, label]) => (
            <button key={id} type="button" role="tab" aria-selected={tab === id} onClick={() => setTab(id)}
              className={`-mb-px shrink-0 border-b-2 px-2.5 py-2 text-[14px] font-semibold ${tab === id ? 'border-accent text-ink' : 'border-transparent text-muted hover:text-ink'}`}>
              {label}{id === 'orders' && openOrders.length ? ` (${openOrders.length})` : ''}
            </button>
          ))}
        </div>
        {tab === 'positions' && <PositionsTable familyId={familyId} positions={portfolio.positions} onSelect={onSymbol} compact />}
        {tab === 'orders' && <OrdersTable orders={openOrders} onCancel={onCancel} onSelect={onSymbol} cancelingId={cancelingId} />}
        {tab === 'history' && <MobileHistory onSymbol={onSymbol} />}
        {tab === 'leaderboard' && <Leaderboard />}
      </Card>
      {trading && (
        <Modal open onClose={() => setTrading(false)} title={`Trade ${symbol}`}>
          <OrderTicket familyId={familyId} symbol={symbol} portfolio={portfolio}
            refreshKey={data.reloadKey} onPlaced={() => data.reload()} />
        </Modal>
      )}
    </div>
  );
}

function MobileHistory({ onSymbol }) {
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
