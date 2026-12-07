// Open positions with live prices. Values shown here are estimates from the
// live price (display only); the server's numbers are the record.
import RollingNumber from '../../components/RollingNumber.jsx';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { liveValue } from './format.js';
import { changePct, formatPct, formatPrice, formatQty, tone, usePrices } from '../../lib/market.js';

export default function PositionsTable({ familyId, positions, onSelect, compact = false }) {
  const live = usePrices(familyId, positions.map((p) => p.symbol));
  if (!positions.length) return <p className="py-6 text-center text-[15px] text-muted">No positions yet.</p>;
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-[14px] tabular-nums">
        <thead className="text-left text-[12px] uppercase tracking-wide text-muted">
          <tr>
            <th className="py-2 pr-3 font-semibold">Symbol</th>
            <th className="py-2 pr-3 text-right font-semibold">Shares</th>
            <th className="py-2 pr-3 text-right font-semibold">Price</th>
            {!compact && <th className="py-2 pr-3 text-right font-semibold">Avg cost</th>}
            <th className="py-2 pr-3 text-right font-semibold">Value</th>
            <th className="py-2 text-right font-semibold">Gain</th>
          </tr>
        </thead>
        <tbody>
          {positions.map((p) => {
            const q = live[p.symbol];
            const price = q?.price ?? p.price;
            const { value, gain } = liveValue(p, price);
            const day = changePct(price, q?.prevClose ?? p.prev_close);
            return (
              <tr key={p.symbol} onClick={onSelect ? () => onSelect(p.symbol) : undefined}
                className={`border-t border-divider ${onSelect ? 'cursor-pointer hover:bg-surface-2/50' : ''}`}>
                <td className="py-2.5 pr-3">
                  <span className="font-semibold">{p.symbol}</span>
                  {p.side === 'short' && <span className="ml-2 rounded-full bg-loss/15 px-2 py-0.5 text-[11px] font-bold text-loss">SHORT</span>}
                  {!compact && <span className="block max-w-48 truncate text-[12px] text-muted">{p.name}</span>}
                </td>
                <td className="py-2.5 pr-3 text-right">{formatQty(p.quantity.replace('-', ''))}</td>
                <td className="py-2.5 pr-3 text-right">
                  <RollingNumber value={Number(price)} format={formatPrice} pulse />
                  {day != null && <span className={`block text-[12px] ${tone(day)}`}>{formatPct(day)}</span>}
                </td>
                {!compact && <td className="py-2.5 pr-3 text-right">{formatPrice(p.avg_cost)}</td>}
                <td className="py-2.5 pr-3 text-right"><RollingNumber value={value} format={formatMoney} pulse /></td>
                <td className={`py-2.5 text-right font-semibold ${tone(gain)}`}><RollingNumber value={gain} format={signedMoney} /></td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
