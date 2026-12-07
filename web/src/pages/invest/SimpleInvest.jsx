// Simple mode: one big balance, one clean chart, Buy and Sell, and lists of
// what you own and what you watch. Market orders in dollars only; limit and
// stop orders, shorts and multi-chart layouts live in Advanced.
import RollingNumber from '../../components/RollingNumber.jsx';
import { useState } from 'react';
import { ArrowDownRight, ArrowUpRight, Wallet } from 'lucide-react';
import { Button, Card } from '../../components/ui.jsx';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { changePct, formatPct, formatPrice, formatQty, tone, usePrices } from '../../lib/market.js';
import { liveValue } from './format.js';
import ModeSwitch from './ModeSwitch.jsx';
import SimpleChart from './SimpleChart.jsx';
import SimpleTrade from './SimpleTrade.jsx';
import SymbolSearch from './SymbolSearch.jsx';

const RANGE_TEXT = { '1D': 'today', '1W': 'past week', '1M': 'past month', '1Y': 'past year', ALL: 'all time' };

export default function SimpleInvest({ familyId, data, symbol, onSymbol, dealOpen = false }) {
  const { portfolio, watchlist } = data;
  const [trade, setTrade] = useState(null); // 'buy' | 'sell'
  // A closed deal gets its own card, so the sheet steps aside for it.
  if (dealOpen && trade) setTrade(null);
  const [hover, setHover] = useState(null);
  const [span, setSpan] = useState(null);
  const symbols = [...portfolio.positions.map((p) => p.symbol), ...watchlist.map((w) => w.symbol), symbol];
  const live = usePrices(familyId, symbols);

  let value = 0;
  let day = 0;
  for (const p of portfolio.positions) {
    const q = live[p.symbol];
    value += liveValue(p, q?.price).value;
    const prev = Number(q?.prevClose ?? p.prev_close);
    const px = Number(q?.price ?? p.price);
    day += Number.isFinite(prev) && Number.isFinite(px) ? Math.round((px - prev) * Number(p.quantity) * 100) : p.day_change_cents;
  }
  const dayPct = value - day > 0 ? (day / (value - day)) * 100 : null;

  const pos = portfolio.positions.find((p) => p.symbol === symbol);
  const meta = pos ?? watchlist.find((w) => w.symbol === symbol);
  const quote = live[symbol];
  const shownPrice = hover?.price ?? quote?.price ?? meta?.price;
  const spanPct = span ? changePct(hover?.price ?? span.last, span.first) : null;
  const posLive = pos ? liveValue(pos, quote?.price) : null;
  const watched = watchlist.filter((w) => !portfolio.positions.some((p) => p.symbol === w.symbol));

  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-6">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <p className="section-label">Your investments</p>
          <p className="display mt-1 text-[48px] tabular-nums sm:text-[56px]"><RollingNumber value={value} format={formatMoney} pulse splitCents /></p>
          <p className={`mt-1 flex items-center gap-1 text-[16px] font-semibold tabular-nums ${tone(day)}`}>
            {day >= 0 ? <ArrowUpRight className="size-4" /> : <ArrowDownRight className="size-4" />}
            <RollingNumber value={day} format={signedMoney} />{dayPct != null && <>&nbsp;(<RollingNumber value={dayPct} format={formatPct} />)</>}
            <span className="font-medium text-muted"> today</span>
          </p>
        </div>
        <ModeSwitch mode="simple" />
      </header>

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_340px]">
        <Card className="flex flex-col gap-4">
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <p className="truncate text-[15px] text-muted">{meta?.name ?? symbol}</p>
              <p className="display text-[36px] tabular-nums"><RollingNumber value={Number(shownPrice)} format={formatPrice} pulse={!hover} /></p>
              {spanPct != null && (
                <p className={`text-[15px] font-semibold tabular-nums ${tone(spanPct)}`}>
                  {formatPct(spanPct)} <span className="font-medium text-muted">{hover ? '' : RANGE_TEXT[span.range]}</span>
                </p>
              )}
            </div>
            <AssetBadge symbol={symbol} size={48} />
          </div>
          <SimpleChart familyId={familyId} symbol={symbol} onHover={setHover} onChange={setSpan} />
          {pos && (
            <div className="flex flex-wrap items-center justify-between gap-2 rounded-tile bg-surface-2/60 px-4 py-3 text-[15px]">
              <span className="text-muted">
                {pos.side === 'short' ? 'Short' : 'You own'} {formatQty(pos.quantity.replace('-', ''))} {pos.kind === 'crypto' ? '' : 'shares'}
              </span>
              <span className="font-semibold tabular-nums">
                {formatMoney(posLive.value)} <span className={tone(posLive.gain)}>{signedMoney(posLive.gain)}</span>
              </span>
            </div>
          )}
          {pos?.side === 'short' ? (
            <p className="text-center text-[14px] text-muted">This is a short. Switch to Advanced to cover it.</p>
          ) : (
            <div className="grid grid-cols-2 gap-3">
              <Button onClick={() => setTrade('buy')} disabled={!portfolio.controls.trading_enabled}>Buy</Button>
              <Button variant="secondary" onClick={() => setTrade('sell')} disabled={!pos}>Sell</Button>
            </div>
          )}
        </Card>

        <div className="flex flex-col gap-4">
          <SymbolSearch familyId={familyId} onPick={(s) => onSymbol(s)} placeholder="Find a stock or coin" />
          <Card className="p-3">
            <h2 className="section-label px-2 pt-1 pb-2">What you own</h2>
            {portfolio.positions.length === 0 && <p className="px-2 py-3 text-[14px] text-muted">Nothing yet. Pick something and tap Buy.</p>}
            {portfolio.positions.map((p) => {
              const q = live[p.symbol];
              const lv = liveValue(p, q?.price);
              return (
                <AssetRow key={p.symbol} symbol={p.symbol} name={p.name} selected={p.symbol === symbol} onClick={() => onSymbol(p.symbol)}
                  top={<RollingNumber value={lv.value} format={formatMoney} pulse />} bottom={<RollingNumber value={lv.gain} format={signedMoney} />} bottomTone={tone(lv.gain)} />
              );
            })}
          </Card>
          {watched.length > 0 && (
            <Card className="p-3">
              <h2 className="section-label px-2 pt-1 pb-2">Watching</h2>
              {watched.map((w) => {
                const q = live[w.symbol];
                const px = q?.price ?? w.price;
                const pct = changePct(px, q?.prevClose ?? w.prev_close);
                return (
                  <AssetRow key={w.symbol} symbol={w.symbol} name={w.name} selected={w.symbol === symbol} onClick={() => onSymbol(w.symbol)}
                    top={<RollingNumber value={Number(px)} format={formatPrice} pulse />} bottom={formatPct(pct)} bottomTone={tone(pct)} />
                );
              })}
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
