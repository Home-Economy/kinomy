// The phone-width Invest view: portfolio, positions, watchlist, one chart, and
// the order ticket in a sheet.
import { useState } from 'react';
import { ArrowLeftRight } from 'lucide-react';
import { Card, Modal } from '../../components/ui.jsx';
import ChartPanel from './chart/ChartPanel.jsx';
import OrderTicket from './ticket/OrderTicket.jsx';
import PortfolioHeader from './PortfolioHeader.jsx';
import PositionsTable from './PositionsTable.jsx';
import OrdersTable from './OrdersTable.jsx';
import Watchlist from './Watchlist.jsx';
import Leaderboard from './Leaderboard.jsx';
import { useChartTrade } from './useChartTrade.js';

export default function MobileInvest({ familyId, data, symbol, onSymbol, onCancel, cancelingId }) {
  const [trading, setTrading] = useState(false);
  const { portfolio, status, watchlist, setWatchlist, openOrders } = data;
  const trade = useChartTrade({ familyId, symbol, portfolio, openOrders, reload: data.reload, interactive: false });
  return (
    <div className="flex flex-col gap-4">
      <PortfolioHeader familyId={familyId} portfolio={portfolio} status={status} />
      <div className="h-[360px]">
        <ChartPanel familyId={familyId} symbol={symbol} drawingsEnabled={false} trade={trade} />
      </div>
      <button type="button" onClick={() => setTrading(true)}
        className="flex h-12 items-center justify-center gap-2 rounded-full bg-accent text-[16px] font-semibold text-white hover:bg-accent-hover">
        <ArrowLeftRight className="size-5" /> Trade {symbol}
      </button>
      <Card>
        <h2 className="section-label mb-2">Positions</h2>
        <PositionsTable familyId={familyId} positions={portfolio.positions} onSelect={onSymbol} compact />
      </Card>
      {openOrders.length > 0 && (
        <Card>
          <h2 className="section-label mb-1">Open orders</h2>
          <OrdersTable orders={openOrders} onCancel={onCancel} cancelingId={cancelingId} />
        </Card>
      )}
      <Card>
        <h2 className="section-label mb-2">Watchlist</h2>
        <Watchlist familyId={familyId} items={watchlist} onChange={setWatchlist} selected={symbol} onSelect={onSymbol} />
      </Card>
      <Card>
        <h2 className="section-label mb-2">Leaderboard</h2>
        <Leaderboard />
      </Card>
      {trading && (
        <Modal open onClose={() => setTrading(false)} title={`Trade ${symbol}`}>
          <OrderTicket familyId={familyId} symbol={symbol} portfolio={portfolio} onPlaced={() => data.reload()} />
        </Modal>
      )}
    </div>
  );
}
