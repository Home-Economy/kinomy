// The Coinbase-style lower half of an asset page: what you hold, the market
// stats (each label explains itself on tap), a little about the asset, and
// your recent trades in it. Shared by Simple mode and the phone desk.
import { memo, useEffect, useId, useState } from 'react';
import RollingNumber from '../../components/RollingNumber.jsx';
import { Spinner } from '../../components/ui.jsx';
import { api, rpc } from '../../lib/api.js';
import { formatMoney, signedMoney } from '../../lib/money.js';
import { formatCompactUsd, formatPrice, formatQty, tone, usePrice } from '../../lib/market.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { liveValue } from './format.js';
import OrdersTable from './OrdersTable.jsx';

export default function AssetDetails({ familyId, symbol, pos }) {
  const { versions } = useFamily();
  const [info, setInfo] = useState(null); // { inst, stats } for symbol
  const [trades, setTrades] = useState(null);

  useEffect(() => {
    let alive = true;
    Promise.all([
      rpc('instrument', { family_id: familyId, symbol }).catch(() => null),
      api.marketStats(familyId, symbol).then((r) => r.stats).catch(() => null),
    ]).then(([inst, stats]) => { if (alive) setInfo({ symbol, inst, stats }); });
    return () => { alive = false; };
  }, [familyId, symbol]);

  useEffect(() => {
    let alive = true;
    rpc('orders', { family_id: familyId, kid_id: null, status: 'done', before_seq: null, limit: 100 })
      .then((r) => { if (alive) setTrades(r.orders); })
      .catch(() => { if (alive) setTrades([]); });
    return () => { alive = false; };
  }, [familyId, versions.invest]);

  const ready = info?.symbol === symbol;
  const mine = trades?.filter((o) => o.symbol === symbol).slice(0, 5);

  return (
    <div className="flex flex-col gap-8">
      {pos && <Balance familyId={familyId} pos={pos} />}
      <section>
        <h2 className="text-[20px] font-semibold">Stats</h2>
        {!ready ? <div className="grid place-items-center py-8"><Spinner /></div> : <Stats inst={info.inst} stats={info.stats} />}
      </section>
      {ready && info.inst && <About inst={info.inst} />}
      {mine && mine.length > 0 && (
        <section>
          <h2 className="mb-2 text-[20px] font-semibold">Your trades</h2>
          <OrdersTable orders={mine} />
        </section>
      )}
    </div>
  );
}

const Balance = memo(function Balance({ familyId, pos }) {
  const q = usePrice(familyId, pos.symbol);
  const lv = liveValue(pos, q?.price);
  const short = pos.side === 'short';
  const basis = short ? pos.entry_value_cents : pos.cost_basis_cents;
  const pct = basis > 0 ? (lv.gain / basis) * 100 : null;
  const unit = pos.kind === 'crypto' ? pos.symbol.replace('-USD', '') : 'shares';
  return (
    <section>
      <h2 className="text-[20px] font-semibold">{short ? 'Your short' : 'Balance'}</h2>
      <p className="display mt-1 text-[32px] tabular-nums"><RollingNumber value={lv.value} format={formatMoney} pulse splitCents /></p>
      <p className="text-[15px] text-muted tabular-nums">{formatQty(pos.quantity.replace('-', ''))} {unit}</p>
      <dl className="mt-4 grid grid-cols-2 gap-x-6 gap-y-5">
        <Stat label={short ? 'Sold at' : 'Average cost'} help={short ? 'The price you shorted it at.' : 'What you paid for each one, on average.'}>
          {formatPrice(pos.avg_cost)}
        </Stat>
        <Stat label="Total return" help="How much you're up or down since you bought, if you sold right now.">
          <span className={tone(lv.gain)}>
            <RollingNumber value={lv.gain} format={signedMoney} />
            {pct != null && <span className="ml-1 text-[14px]">({pct >= 0 ? '+' : '−'}{Math.abs(pct).toFixed(2)}%)</span>}
          </span>
        </Stat>
      </dl>
    </section>
  );
});

function Stats({ inst, stats }) {
  const crypto = inst?.kind === 'crypto';
  const s = stats ?? {};
  const rows = [
    crypto
      ? ['24h volume', 'How many dollars of it people traded in the last 24 hours.', formatCompactUsd(s.volume_usd)]
      : ['Open', 'The price when the market opened today.', formatPrice(s.open)],
    crypto
      ? ['30-day volume', 'How many dollars of it people traded in the last 30 days.', formatCompactUsd(s.volume_30d_usd)]
      : ['Previous close', 'The price when the market closed last trading day.', formatPrice(inst?.prev_close)],
    [crypto ? '24h high' : 'Day high', crypto ? 'The highest price in the last 24 hours.' : 'The highest price today.', formatPrice(s.high)],
    [crypto ? '24h low' : 'Day low', crypto ? 'The lowest price in the last 24 hours.' : 'The lowest price today.', formatPrice(s.low)],
    ['52-week high', 'The highest price in the past year.', formatPrice(s.high_52w)],
    ['52-week low', 'The lowest price in the past year.', formatPrice(s.low_52w)],
  ];
  if (crypto && s.all_time_high) {
    const at = s.all_time_high_at ? new Date(s.all_time_high_at).toLocaleDateString('en-US', { month: 'short', year: 'numeric' }) : null;
    rows.push(['All-time high', `The highest price it has ever traded at on Coinbase${at ? `, in ${at}` : ''}.`, formatPrice(s.all_time_high)]);
  }
  return (
    <dl className="mt-4 grid grid-cols-2 gap-x-6 gap-y-5">
      {rows.map(([label, help, value]) => <Stat key={label} label={label} help={help}>{value}</Stat>)}
    </dl>
  );
}

function About({ inst }) {
  const kind = inst.kind === 'crypto' ? 'Crypto' : inst.kind === 'etf' ? 'ETF (a basket of stocks)' : 'Stock';
  return (
    <section>
      <h2 className="text-[20px] font-semibold">About {inst.name ?? inst.symbol}</h2>
      <dl className="mt-4 grid grid-cols-2 gap-x-6 gap-y-5">
        <Stat label="Type">{kind}</Stat>
        {inst.exchange && <Stat label="Traded on">{inst.kind === 'crypto' ? 'Coinbase' : inst.exchange}</Stat>}
        <Stat label="Fractional" help="Whether you can buy part of one instead of a whole one.">{inst.fractionable ? 'Yes' : 'Whole shares only'}</Stat>
        {inst.kind !== 'crypto' && (
          <Stat label="Can short" help="Whether you can bet on the price going down, in Advanced mode.">{inst.shortable ? 'Yes' : 'No'}</Stat>
        )}
      </dl>
    </section>
  );
}

/** A label/value pair. With help, the dotted label opens a short explanation. */
function Stat({ label, help, children }) {
  const [open, setOpen] = useState(false);
  const id = useId();
  return (
    <div className="relative min-w-0">
      <dt className="text-[14px] text-muted">
        {help ? (
          <button type="button" aria-expanded={open} aria-controls={id} onClick={() => setOpen((o) => !o)} onBlur={() => setOpen(false)}
            className="border-b border-dotted border-muted/70 text-left leading-tight hover:text-ink">
            {label}
          </button>
        ) : label}
      </dt>
      <dd className="mt-1 truncate text-[17px] font-semibold tabular-nums">{children}</dd>
      {help && open && (
        <p id={id} role="tooltip"
          className="absolute top-6 left-0 z-20 w-56 rounded-tile bg-surface-3 px-3 py-2 text-[13px] font-normal text-ink shadow-lg ring-1 ring-edge">
          {help}
        </p>
      )}
    </div>
  );
}
