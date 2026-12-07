// The kid's investing summary across the top of the desk, valued at live prices.
import RollingNumber from '../../components/RollingNumber.jsx';
import { Clock, TriangleAlert } from 'lucide-react';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { tone, usePrices } from '../../lib/market.js';
import { liveValue } from './format.js';

export default function PortfolioHeader({ familyId, portfolio, status, compact = false, actions = null }) {
  const live = usePrices(familyId, portfolio.positions.map((p) => p.symbol));
  let value = 0;
  let day = 0;
  for (const p of portfolio.positions) {
    const q = live[p.symbol];
    value += liveValue(p, q?.price).value;
    // No previous close yet (a coin's first day) is no change, not a move from 0.
    const prevRaw = q?.prevClose ?? p.prev_close;
    const pxRaw = q?.price ?? p.price;
    const prev = prevRaw == null ? NaN : Number(prevRaw);
    const px = pxRaw == null ? NaN : Number(pxRaw);
    day += prev > 0 && Number.isFinite(px) ? Math.round((px - prev) * Number(p.quantity) * 100) : p.day_change_cents;
  }
  const delayed = status && (status.stock_feed_stale || status.crypto_feed_stale);
  return (
    <div className={`flex flex-wrap items-end gap-x-8 gap-y-2 ${compact ? '' : 'rounded-tile bg-surface ring-1 ring-inset ring-edge px-5 py-4 ring-1 ring-inset ring-edge'}`}>
      <div>
        <p className="section-label">Investing</p>
        <p className="display text-[34px] tabular-nums"><RollingNumber value={value} format={formatMoney} pulse splitCents /></p>
      </div>
      <Stat label="Today" value={<RollingNumber value={day} format={signedMoney} />} className={tone(day)} />
      <Stat label="Buying power" value={formatMoney(portfolio.buying_power_cents)} />
      {!compact && <Stat label="Limit" value={`${formatMoney(portfolio.invested_cents)} of ${formatMoney(portfolio.cap_cents)}`} />}
      <div className="ml-auto flex flex-wrap items-center gap-2">
        {status?.stocks_enabled && !status.market_open && (
          <Badge icon={Clock}>Stock market closed{status.next_open ? ` · opens ${new Date(status.next_open).toLocaleString('en-US', { weekday: 'short', hour: 'numeric', minute: '2-digit' })}` : ''}</Badge>
        )}
        {delayed && <Badge icon={TriangleAlert} warn>Prices delayed</Badge>}
        {!portfolio.controls.trading_enabled && <Badge icon={TriangleAlert} warn>Trading is off</Badge>}
        {actions}
      </div>
    </div>
  );
}

function Stat({ label, value, className = '' }) {
  return (
    <div>
      <p className="text-[13px] text-muted">{label}</p>
      <p className={`text-[18px] font-semibold tabular-nums ${className}`}>{value}</p>
    </div>
  );
}

function Badge({ icon: Icon, warn, children }) {
  return (
    <span className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-[13px] font-semibold ${warn ? 'bg-caramel/15 text-caramel' : 'bg-surface-2 text-muted'}`}>
      <Icon className="size-3.5" /> {children}
    </span>
  );
}
