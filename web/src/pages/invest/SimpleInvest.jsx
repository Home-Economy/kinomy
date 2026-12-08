// Simple mode: one big balance, one clean chart, Buy and Sell, and lists of
// what you own and what you watch. Market orders in dollars only; limit and
// stop orders, shorts and multi-chart layouts live in Advanced.
import { memo, useMemo, useState } from 'react';
import { ArrowDownRight, ArrowUpRight, Wallet } from 'lucide-react';
import RollingNumber from '../../components/RollingNumber.jsx';
import { Button, Card } from '../../components/ui.jsx';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { changePct, formatPct, formatPrice, tone, usePrice, usePrices } from '../../lib/market.js';
import { dayChange, liveValue } from './format.js';
import ModeSwitch from './ModeSwitch.jsx';
import AssetDetails from './AssetDetails.jsx';
import SimpleChart from './SimpleChart.jsx';
import SimpleTrade from './SimpleTrade.jsx';
import SymbolSearch from './SymbolSearch.jsx';

const pctAbs = (n) => `${n.toFixed(2)}%`;
const RANGE_TEXT = { '1D': 'today', '1W': 'past week', '1M': 'past month', '1Y': 'past year', ALL: 'all time' };

export default function SimpleInvest({ familyId, data, symbol, onSymbol, dealOpen = false }) {
  const { portfolio, watchlist } = data;
  const [trade, setTrade] = useState(null); // 'buy' | 'sell'
  // A closed deal gets its own card, so the sheet steps aside for it.
  if (dealOpen && trade) setTrade(null);
  const [hover, setHover] = useState(null);
  const [span, setSpan] = useState(null);

  const pos = useMemo(() => portfolio.positions.find((p) => p.symbol === symbol), [portfolio.positions, symbol]);
  const meta = useMemo(() => pos ?? watchlist.find((w) => w.symbol === symbol), [pos, watchlist, symbol]);
  const watched = useMemo(
    () => watchlist.filter((w) => !portfolio.positions.some((p) => p.symbol === w.symbol)),
    [watchlist, portfolio.positions],
  );

  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-6">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <PortfolioTotal familyId={familyId} positions={portfolio.positions} />
        <ModeSwitch mode="simple" />
      </header>

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_340px]">
        <div className="flex min-w-0 flex-col gap-6">
        <Card className="flex flex-col gap-4">
          <SelectedAssetHeader familyId={familyId} symbol={symbol} meta={meta} hover={hover} span={span} />
          <SimpleChart familyId={familyId} symbol={symbol} onHover={setHover} onChange={setSpan} />
          {pos?.side === 'short' ? (
            <p className="text-center text-[14px] text-muted">This is a short. Switch to Advanced to cover it.</p>
          ) : (
            <div className="grid grid-cols-2 gap-3">
              <Button onClick={() => setTrade('buy')} disabled={!portfolio.controls.trading_enabled}>Buy</Button>
              <Button variant="secondary" onClick={() => setTrade('sell')} disabled={!pos}>Sell</Button>
            </div>
          )}
        </Card>
        <Card>
          <AssetDetails familyId={familyId} symbol={symbol} pos={pos} />
        </Card>
        </div>

        <div className="flex flex-col gap-4">
          <SymbolSearch familyId={familyId} onPick={(s) => onSymbol(s)} placeholder="Find a stock or coin" />
          <Card className="p-3">
            <h2 className="section-label px-2 pt-1 pb-2">What you own</h2>
            {portfolio.positions.length === 0 && <p className="px-2 py-3 text-[14px] text-muted">Nothing yet. Pick something and tap Buy.</p>}
            {portfolio.positions.map((p) => (
              <OwnedAssetRow key={p.symbol} familyId={familyId} pos={p} selected={p.symbol === symbol} onSelect={onSymbol} />
            ))}
          </Card>
          {watched.length > 0 && (
            <Card className="p-3">
              <h2 className="section-label px-2 pt-1 pb-2">Watching</h2>
              {watched.map((w) => (
                <WatchedAssetRow key={w.symbol} familyId={familyId} item={w} selected={w.symbol === symbol} onSelect={onSymbol} />
              ))}
            </Card>
          )}
          <Card className="flex items-center gap-3 p-4">
            <span className="grid size-10 place-items-center rounded-full bg-accent/15 text-accent-text"><Wallet className="size-5" /></span>
            <div>
              <p className="text-[13px] text-muted">Ready to invest</p>
              <p className="text-[18px] font-semibold tabular-nums">{formatMoney(Math.min(portfolio.buying_power_cents, Math.max(portfolio.cap_cents - portfolio.invested_cents, 0)))}</p>
              {portfolio.cap_cents - portfolio.invested_cents < portfolio.buying_power_cents && (
                <p className="text-[12px] text-muted">Limit {formatMoney(portfolio.cap_cents)} · {formatMoney(portfolio.buying_power_cents)} in cash</p>
              )}
            </div>
          </Card>
        </div>
      </div>

      {trade && (
        <SimpleTrade familyId={familyId} symbol={symbol} side={trade} portfolio={portfolio}
          onClose={() => setTrade(null)} onPlaced={() => data.reload()} />
      )}
    </div>
  );
}

const PortfolioTotal = memo(function PortfolioTotal({ familyId, positions }) {
  const live = usePrices(familyId, positions.map((p) => p.symbol));
  let value = 0;
  let day = 0;
  for (const p of positions) {
    const q = live[p.symbol];
    value += liveValue(p, q?.price).value;
    day += dayChange(p, q?.price, q?.prevClose ?? p.prev_close);
  }
  const dayPct = value - day > 0 ? (day / (value - day)) * 100 : null;
  return (
    <div>
      <p className="section-label">Your investments</p>
      <p className="display mt-1 text-[48px] tabular-nums sm:text-[56px]"><RollingNumber value={value} format={formatMoney} pulse splitCents /></p>
      <p className={`mt-1 flex items-center gap-1 text-[16px] font-semibold tabular-nums ${tone(day)}`}>
        {day >= 0 ? <ArrowUpRight className="size-4" /> : <ArrowDownRight className="size-4" />}
        <RollingNumber value={day} format={signedMoney} />{dayPct != null && <>&nbsp;(<RollingNumber value={dayPct} format={formatPct} />)</>}
        <span className="font-medium text-muted"> today</span>
      </p>
    </div>
  );
});

const SelectedAssetHeader = memo(function SelectedAssetHeader({ familyId, symbol, meta, hover, span }) {
  const quote = usePrice(familyId, symbol);
  const shownPrice = hover?.price ?? quote?.price ?? meta?.price;
  const endPrice = hover?.price ?? (Number.isFinite(Number(quote?.price)) ? Number(quote.price) : span?.last);
  const spanPct = span ? changePct(endPrice, span.first) : null;
  const spanCents = span && Number.isFinite(endPrice) ? Math.round((endPrice - span.first) * 100) : null;
  return (
    <div className="flex items-start justify-between gap-3">
      <div className="min-w-0">
        <p className="truncate text-[15px] text-muted">{meta?.name ?? symbol}</p>
        <p className="display text-[36px] tabular-nums"><RollingNumber value={Number(shownPrice)} format={formatPrice} pulse={!hover} /></p>
        {spanPct != null && (
          <p className={`flex items-center gap-1 text-[15px] font-semibold tabular-nums ${tone(spanPct)}`}>
            {spanPct >= 0 ? <ArrowUpRight className="size-4" /> : <ArrowDownRight className="size-4" />}
            <span>
              {spanCents != null && <><RollingNumber value={Math.abs(spanCents)} format={formatMoney} />{' '}</>}
              (<RollingNumber value={Math.abs(spanPct)} format={pctAbs} />)
              <span className="font-medium text-muted"> {hover ? '' : RANGE_TEXT[span.range]}</span>
            </span>
          </p>
        )}
      </div>
      <AssetBadge symbol={symbol} size={48} />
    </div>
  );
});

const OwnedAssetRow = memo(function OwnedAssetRow({ familyId, pos, selected, onSelect }) {
  const q = usePrice(familyId, pos.symbol);
  const lv = liveValue(pos, q?.price);
  return (
    <AssetRow symbol={pos.symbol} name={pos.name} selected={selected} onClick={() => onSelect(pos.symbol)}
      top={<RollingNumber value={lv.value} format={formatMoney} pulse />} bottom={<RollingNumber value={lv.gain} format={signedMoney} />} bottomTone={tone(lv.gain)} />
  );
});

const WatchedAssetRow = memo(function WatchedAssetRow({ familyId, item, selected, onSelect }) {
  const q = usePrice(familyId, item.symbol);
  const px = q?.price ?? item.price;
  const pct = changePct(px, q?.prevClose ?? item.prev_close);
  return (
    <AssetRow symbol={item.symbol} name={item.name} selected={selected} onClick={() => onSelect(item.symbol)}
      top={<RollingNumber value={Number(px)} format={formatPrice} pulse />} bottom={formatPct(pct)} bottomTone={tone(pct)} />
  );
});

function AssetRow({ symbol, name, top, bottom, bottomTone, selected, onClick }) {
  return (
    <button type="button" onClick={onClick}
      className={`flex w-full items-center gap-3 rounded-tile px-2 py-2.5 text-left transition ${selected ? 'bg-surface-2' : 'hover:bg-surface-2/60'}`}>
      <AssetBadge symbol={symbol} />
      <span className="min-w-0 flex-1">
        <span className="block truncate text-[15px] font-semibold">{name ?? symbol}</span>
        <span className="block text-[13px] text-muted">{symbol.replace('-USD', '')}</span>
      </span>
      <span className="text-right tabular-nums">
        <span className="block text-[15px] font-semibold">{top}</span>
        <span className={`block text-[13px] ${bottomTone}`}>{bottom}</span>
      </span>
    </button>
  );
}

function AssetBadge({ symbol, size = 38 }) {
  let h = 0;
  for (const c of symbol) h = (h * 31 + c.charCodeAt(0)) % 360;
  const label = symbol.replace('-USD', '');
  return (
    <span aria-hidden className="grid shrink-0 place-items-center rounded-full font-bold text-white"
      style={{ width: size, height: size, fontSize: size * (label.length > 3 ? 0.26 : 0.32), background: `hsl(${h} 55% 42%)` }}>
      {label.slice(0, 4)}
    </span>
  );
}
