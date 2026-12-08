import { ArrowDownLeft, ArrowUpRight, CalendarDays, CircleMinus, Landmark, Percent, BadgeCheck, UserX, ArrowLeftRight, ShoppingBag, Undo2, TrendingDown, TrendingUp } from 'lucide-react';
import { Avatar, Button, Card, EmptyState } from '../../components/ui.jsx';
import { MINUS, formatMoney } from '../../lib/money.js';
import { relative } from '../../lib/dates.js';

const ICONS = {
  savings_deposit: Landmark,
  savings_withdrawal: Landmark,
  interest: Percent,
  allowance: CalendarDays,
  chore_payout: BadgeCheck,
  parent_charge: CircleMinus,
  member_removal: UserX,
  store_purchase: ShoppingBag,
  store_refund: Undo2,
  trade_buy: TrendingUp,
  trade_sell: TrendingDown,
  short_open: TrendingDown,
  short_cover: TrendingUp,
  margin_call: TrendingUp,
  position_closeout: TrendingDown,
};

const TRADE = {
  trade_buy: 'Bought',
  trade_sell: 'Sold',
  short_open: 'Shorted',
  short_cover: 'Covered',
  margin_call: 'Margin call',
  position_closeout: 'Closed out',
};

function title(item, isParent) {
  const from = item.from?.display_name ?? 'Family bank';
  const to = item.to?.display_name ?? 'Family bank';
  if (TRADE[item.kind]) {
    const who = item.from?.display_name ?? item.to?.display_name;
    return `${isParent && who ? `${who} · ` : ''}${TRADE[item.kind]} ${item.memo ?? ''}`.trim();
  }
  switch (item.kind) {
    case 'savings_deposit': return isParent ? `${from} saved` : 'Moved to Savings';
    case 'savings_withdrawal': return isParent ? `${to} took from Savings` : 'Moved from Savings';
    case 'interest': return isParent ? `Interest to ${to}` : 'Interest';
    case 'allowance': return isParent ? `Allowance to ${to}` : 'Allowance';
    case 'chore_payout': return item.memo ?? 'Chore';
    case 'member_removal': return `${from} left`;
    case 'store_purchase': return isParent ? `${from} at the store` : 'Store';
    case 'store_refund': return isParent ? `Store refund to ${to}` : 'Store refund';
    default:
      if (item.direction === 'in') return from;
      if (item.direction === 'out') return to;
      return `${from} → ${to}`;
  }
}

function subtitle(item, isParent) {
  const when = relative(item.created_at);
  const label = {
    payment: item.memo ?? 'Payment',
    parent_send: item.memo ?? 'Payment',
    request_payment: item.memo ?? 'Request',
    parent_charge: item.memo ? `Charge · ${item.memo}` : 'Charge',
    chore_payout: isParent ? `Chore · ${item.to?.display_name ?? ''}` : 'Chore',
    interest: 'Savings',
    store_purchase: item.memo ?? 'Store',
    store_refund: item.memo?.replace(/^Refund: /, '') ?? 'Refund',
    trade_buy: 'Investing',
    trade_sell: 'Investing',
    short_open: 'Investing',
    short_cover: 'Investing',
    margin_call: 'Short bought back',
    position_closeout: 'Investing',
  }[item.kind];
  // Sells and covers settle a profit or loss; the amount is what came back to Cash.
  // It replaces "Investing", which the trade icon and title already say.
  if (item.pnl_cents) {
    const pnl = item.pnl_cents > 0 ? `Made ${formatMoney(item.pnl_cents)}` : `Lost ${formatMoney(-item.pnl_cents)}`;
    return `${pnl} · ${when}`;
  }
  return label ? `${label} · ${when}` : when;
}

export function ActivityRow({ item, isParent, index = 0 }) {
  const Icon = ICONS[item.kind]
    ?? (item.direction === 'in' ? ArrowDownLeft : item.direction === 'out' ? ArrowUpRight : ArrowLeftRight);
  const person = ['payment', 'request_payment', 'parent_send'].includes(item.kind)
    ? (item.direction === 'out' ? item.to : item.from) : null;
  const amount = item.direction === 'in' ? `+${formatMoney(item.amount_cents)}`
    : item.direction === 'out' ? `${MINUS}${formatMoney(item.amount_cents)}` : formatMoney(item.amount_cents);
  return (
    <li className="motion-rise flex items-center gap-3 py-3" style={{ animationDelay: `${Math.min(index, 8) * 35}ms` }}>
      {person && item.direction !== 'other'
        ? <Avatar name={person.display_name} size={40} />
        : <span className="grid size-10 shrink-0 place-items-center rounded-full bg-surface-2 text-ink ring-1 ring-inset ring-edge"><Icon className="size-[18px]" /></span>}
      <div className="min-w-0 flex-1">
        <p className="truncate text-[15px] font-semibold">{title(item, isParent)}</p>
        <p className="truncate text-[14px] text-muted">{subtitle(item, isParent)}</p>
      </div>
      <span className={`text-[16px] font-semibold tabular-nums ${item.direction === 'in' ? 'text-gain' : 'text-ink'}`}>{amount}</span>
    </li>
  );
}

export default function ActivityList({ items, isParent, hasMore, onMore }) {
  return (
    <Card>
      <h2 className="section-label mb-1">Activity</h2>
      {items.length === 0 ? (
        <EmptyState pose="tossing" title="Nothing here yet"
          body={isParent ? 'Send some money or post a chore to get started.' : 'Do a chore or ask for your allowance.'} />
      ) : (
        <>
          <ul className="divide-y divide-divider">
            {items.map((item, i) => <ActivityRow key={item.transaction_id} item={item} isParent={isParent} index={i} />)}
          </ul>
          {hasMore && <div className="pt-3 text-center"><Button variant="ghost" onClick={onMore}>Show more</Button></div>}
        </>
      )}
    </Card>
  );
}
