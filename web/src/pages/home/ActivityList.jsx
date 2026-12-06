import { ArrowDownLeft, ArrowUpRight, CalendarDays, CircleMinus, Landmark, Percent, BadgeCheck, UserX, ArrowLeftRight, ShoppingBag, Undo2, TrendingDown, TrendingUp } from 'lucide-react';
import { Avatar, Button, EmptyState, Glyph, Money, Section } from '../../components/ui.jsx';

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
  const when = new Date(item.created_at).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });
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
  return label ? `${label} · ${when}` : when;
}

export function ActivityRow({ item, isParent }) {
  const Icon = ICONS[item.kind]
    ?? (item.direction === 'in' ? ArrowDownLeft : item.direction === 'out' ? ArrowUpRight : ArrowLeftRight);
  const person = ['payment', 'request_payment', 'parent_send'].includes(item.kind)
    ? (item.direction === 'out' ? item.to : item.from) : null;
  const cents = item.direction === 'in' ? item.amount_cents : item.direction === 'out' ? -item.amount_cents : null;
  const tone = item.kind === 'chore_payout' || item.kind === 'allowance' || item.kind === 'interest' ? 'gain' : 'neutral';
  return (
    <li className="flex items-center gap-3 py-3">
      {person && item.direction !== 'other'
        ? <Avatar name={person.display_name} size={36} />
        : <Glyph icon={Icon} tone={tone} />}
      <div className="min-w-0 flex-1">
        <p className="truncate text-[15px] font-semibold leading-snug">{title(item, isParent)}</p>
        <p className="truncate text-[13px] leading-snug text-muted">{subtitle(item, isParent)}</p>
      </div>
      {cents == null
        ? <Money cents={item.amount_cents} className="text-[15px] font-semibold text-ink-2" />
        : <Money cents={cents} signed className="text-[15px] font-semibold" />}
    </li>
  );
}

/** "Today", "Yesterday", "Monday", or "Nov 28". */
function dayLabel(date) {
  const d = new Date(date);
  const start = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  const days = Math.round((start(new Date()) - start(d)) / 86_400_000);
  if (days === 0) return 'Today';
  if (days === 1) return 'Yesterday';
  if (days < 7) return d.toLocaleDateString('en-US', { weekday: 'long' });
  return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: d.getFullYear() === new Date().getFullYear() ? undefined : 'numeric' });
}

function byDay(items) {
  const groups = [];
  for (const item of items) {
    const label = dayLabel(item.created_at);
    if (groups.at(-1)?.label !== label) groups.push({ label, items: [] });
    groups.at(-1).items.push(item);
  }
  return groups;
}

export default function ActivityList({ items, isParent, hasMore, onMore }) {
  return (
    <Section title={isParent ? 'Family activity' : 'Activity'}>
      {items.length === 0 ? (
        <div className="rounded-lg border border-line bg-surface">
          <EmptyState pose="tossing" title="Nothing’s moved yet"
            body={isParent ? 'Send an allowance or post a chore, and every payment shows up here.' : 'When you get paid, spend or save, it shows up here.'} />
        </div>
      ) : (
        <div className="flex flex-col gap-4">
          {byDay(items).map((g) => (
            <div key={g.label}>
              <h3 className="py-1.5 text-[12px] font-semibold text-muted">{g.label}</h3>
              <ul className="divide-y divide-line border-t border-line">
                {g.items.map((item) => <ActivityRow key={item.transaction_id} item={item} isParent={isParent} />)}
              </ul>
            </div>
          ))}
          {hasMore && <div className="text-center"><Button variant="quiet" size="sm" onClick={onMore}>Show earlier</Button></div>}
        </div>
      )}
    </Section>
  );
}
