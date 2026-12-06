import { useEffect, useState } from 'react';
import { Link } from 'react-router';
import { ArrowDownLeft, ArrowUpRight, ChevronRight, CircleCheck, CircleMinus, ClipboardCheck, Landmark, QrCode, ShoppingBag, Snowflake, TrendingUp } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, ErrorText, Money, Notice, Section, Skeleton, Status } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney, formatRate } from '../../lib/money.js';
import { allowanceText } from '../kids/allowance.js';
import PayCodeModal from '../store/PayCodeModal.jsx';
import ActivityList from './ActivityList.jsx';
import MoneyFlow from './MoneyFlow.jsx';
import RequestsSection from './RequestsSection.jsx';
import SavingsModal from './SavingsModal.jsx';

export default function HomePage() {
  const { home, activity, activityHasMore, loadMoreActivity, isParent } = useFamily();
  const [flow, setFlow] = useState(null); // pay | send | request | charge

  if (!home) return <HomeSkeleton />;

  return (
    <div className="flex flex-col gap-8 lg:grid lg:grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)] lg:items-start lg:gap-10">
      <div className="flex flex-col gap-7 lg:sticky lg:top-9">
        {isParent ? <ParentSummary home={home} onFlow={setFlow} /> : <Wallet home={home} onFlow={setFlow} />}
      </div>
      <div className="flex flex-col gap-7">
        <RequestsSection />
        <ActivityList items={activity} isParent={isParent} hasMore={activityHasMore} onMore={loadMoreActivity} />
      </div>
      {flow && <MoneyFlow mode={flow} onClose={() => setFlow(null)} />}
    </div>
  );
}

/* ---------- Teen: the wallet ---------- */

function Wallet({ home, onFlow }) {
  const { familyId } = useFamily();
  const askPin = usePin();
  const [savings, setSavings] = useState(false);
  const [payCode, setPayCode] = useState(null);
  const [payCodeError, setPayCodeError] = useState(null);
  const { cash_cents: cash = 0, savings_cents: saved = 0, week_change_cents: week } = home.balances;
  const frozen = home.me.frozen;
  const limit = home.me.daily_send_limit_cents;
  const sent = home.me.sent_today_cents ?? 0;

  // A QR pay code for the register (PIN first). Returns the new code, or null if canceled.
  async function newPayCode() {
    const code = await askPin((pin) => rpc('create_pay_code', { family_id: familyId, pin }),
      { subtitle: 'Show a code to pay at the family store' });
    if (code) setPayCode(code);
    return code;
  }

  return (
    <>
      <section aria-labelledby="cash-label" className="flex flex-col gap-1">
        <p className="text-[14px] text-muted">Hi, {home.me.display_name}</p>
        <h1 id="cash-label" className="mt-3 text-[14px] font-semibold text-ink-2">Cash</h1>
        <p className="money-display text-[56px] sm:text-[68px]">{formatMoney(cash)}</p>
        {week != null && week !== 0 && (
          <p className="mt-1 flex items-center gap-1.5 text-[14px] text-muted">
            <Money cents={week} signed tone={week > 0 ? 'text-gain' : 'text-loss'} className="font-semibold" /> this week
          </p>
        )}
      </section>

      {frozen && (
        <Notice tone="warn" icon={Snowflake}>
          <strong className="font-semibold">A parent froze your wallet.</strong> You can still get paid and move money into Savings.
        </Notice>
      )}

      <div className="grid grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] gap-2">
        <Button size="lg" disabled={frozen} onClick={() => onFlow('pay')}><ArrowUpRight className="size-5" /> Pay</Button>
        <Button size="lg" variant="secondary" onClick={() => onFlow('request')}><ArrowDownLeft className="size-5" /> Request</Button>
        <Button size="lg" variant="secondary" disabled={frozen} aria-label="Pay at the family store" title="Pay at the family store"
          onClick={() => { setPayCodeError(null); return newPayCode().catch(setPayCodeError); }}>
          <QrCode className="size-5" /><span className="hidden sm:inline">Store</span>
        </Button>
      </div>
      <ErrorText error={payCodeError} />

      <div className="grid grid-cols-2 divide-x divide-line overflow-hidden rounded-lg border border-line bg-surface">
        <button type="button" onClick={() => setSavings(true)}
          className="group flex flex-col gap-1 p-4 text-left transition-colors hover:bg-surface-2">
          <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink-2"><Landmark className="size-4 text-accent-text" /> Savings</span>
          <Money cents={saved} className="text-[22px] font-semibold" />
          <span className="text-[13px] text-muted">Earns {formatRate(home.family.savings_rate_bps)} a year</span>
        </button>
        {home.investing ? (
          <Link to="/invest" className="flex flex-col gap-1 p-4 transition-colors hover:bg-surface-2">
            <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink-2"><TrendingUp className="size-4 text-accent-text" /> Investing</span>
            <Money cents={home.investing.value_cents} className="text-[22px] font-semibold" />
            <span className="text-[13px] text-muted">
              {home.investing.day_change_cents
                ? <><Money cents={home.investing.day_change_cents} signed tone={home.investing.day_change_cents > 0 ? 'text-gain' : 'text-loss'} /> today</>
                : 'Simulated trades'}
            </span>
          </Link>
        ) : (
          <div className="flex flex-col gap-1 p-4">
            <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink-2"><TrendingUp className="size-4" /> Investing</span>
            <span className="text-[13px] text-muted">Not set up in this family</span>
          </div>
        )}
      </div>

      {limit != null && (
        <div className="flex flex-col gap-2">
          <div className="flex items-baseline justify-between text-[13px]">
            <span className="font-semibold text-ink-2">Sent today</span>
            <span className="text-muted"><Money cents={sent} className="text-ink" /> of {formatMoney(limit)} daily limit</span>
          </div>
          <div className="h-1.5 overflow-hidden rounded-full bg-surface-2" role="progressbar" aria-label="Daily sending limit used"
            aria-valuemin={0} aria-valuemax={limit} aria-valuenow={Math.min(sent, limit)}>
            <div className={`h-full rounded-full ${sent >= limit ? 'bg-warn' : 'bg-accent'}`} style={{ width: `${Math.min(100, (sent / Math.max(limit, 1)) * 100)}%` }} />
          </div>
        </div>
      )}

      {savings && <SavingsModal onClose={() => setSavings(false)} />}
      {payCode && <PayCodeModal code={payCode} onNewCode={newPayCode} onClose={() => setPayCode(null)} />}
    </>
  );
}

/* ---------- Parent: what needs me, and how the kids are doing ---------- */

function ParentSummary({ home, onFlow }) {
  const { familyId, version } = useFamily();
  const [kids, setKids] = useState(null);
  const [toReview, setToReview] = useState(null);

  useEffect(() => {
    let live = true;
    rpc('kids', { family_id: familyId }).then((r) => live && setKids(r.kids), () => live && setKids([]));
    rpc('chores', { family_id: familyId }).then(
      (r) => live && setToReview(r.occurrences.filter((o) => o.status === 'submitted').length),
      () => live && setToReview(0),
    );
    return () => { live = false; };
  }, [familyId, version]);

  const issued = -(home.balances.treasury_cents ?? 0);
  const handOver = home.to_hand_over_count ?? 0;
  const todo = [
    toReview > 0 && { to: '/chores', icon: ClipboardCheck, text: `${toReview} ${toReview === 1 ? 'chore' : 'chores'} to review`, sub: 'Approve to pay, or send back with a note' },
    handOver > 0 && { to: '/store', icon: ShoppingBag, text: `${handOver} store ${handOver === 1 ? 'order' : 'orders'} to hand over`, sub: 'Already paid from the phone' },
  ].filter(Boolean);

  return (
    <>
      <header>
        <p className="text-[14px] text-muted">Hi, {home.me.display_name}</p>
        <h1 className="title mt-1 text-[30px]">The {home.family.name} family bank</h1>
      </header>

      <Section title="Needs you">
        {toReview == null ? <Skeleton className="h-14 w-full rounded-md" /> : todo.length === 0 ? (
          <p className="flex items-center gap-2 rounded-md border border-dashed border-line-strong px-4 py-3.5 text-[14px] text-muted">
            <CircleCheck className="size-4 text-gain" /> Nothing waiting on you.
          </p>
        ) : (
          <ul className="flex flex-col gap-2">
            {todo.map((t) => (
              <li key={t.to}>
                <Link to={t.to} className="flex items-center gap-3 rounded-md border border-line bg-surface px-4 py-3 transition-colors hover:border-line-strong hover:bg-surface-2">
                  <t.icon className="size-5 shrink-0 text-accent-text" />
                  <span className="min-w-0 flex-1">
                    <span className="block text-[15px] font-semibold">{t.text}</span>
                    <span className="block text-[13px] text-muted">{t.sub}</span>
                  </span>
                  <ChevronRight className="size-4 text-muted" />
                </Link>
              </li>
            ))}
          </ul>
        )}
      </Section>

      <div className="grid grid-cols-2 gap-2">
        <Button size="lg" onClick={() => onFlow('send')}><ArrowUpRight className="size-5" /> Send</Button>
        <Button size="lg" variant="secondary" onClick={() => onFlow('charge')}><CircleMinus className="size-5" /> Charge</Button>
      </div>

      <Section title="Kids" action={<Link to="/kids" className="text-[13px] font-semibold text-accent-text hover:underline">Manage</Link>}>
        {kids == null ? <Skeleton className="h-28 w-full rounded-lg" /> : kids.length === 0 ? (
          <p className="text-[14px] text-muted">No kids yet. <Link to="/kids" className="font-semibold text-accent-text hover:underline">Invite one</Link> to start the economy.</p>
        ) : (
          <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
            {kids.map((k) => (
              <li key={k.membership_id}>
                <Link to={`/kids?kid=${k.membership_id}`} className="flex items-center gap-3 px-4 py-3 transition-colors hover:bg-surface-2">
                  <Avatar name={k.display_name} size={36} />
                  <span className="min-w-0 flex-1">
                    <span className="flex items-center gap-2 text-[15px] font-semibold">
                      {k.display_name}
                      {k.frozen && <Status tone="warn">Frozen</Status>}
                    </span>
                    <span className="block truncate text-[13px] text-muted">{k.allowance ? `Allowance ${allowanceText(k.allowance)}` : 'No allowance'}</span>
                  </span>
                  <span className="flex flex-col items-end">
                    <Money cents={k.cash_cents} className="text-[15px] font-semibold" />
                    <span className="text-[12px] text-muted"><Money cents={k.savings_cents} /> saved</span>
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </Section>

      <p className="text-[13px] leading-relaxed text-muted">
        The family bank never runs out. {issued > 0
          ? <>You&rsquo;ve put <Money cents={issued} className="font-semibold text-ink-2" /> into your family&rsquo;s economy so far.</>
          : issued < 0 ? <>The bank has taken in <Money cents={-issued} className="font-semibold text-ink-2" /> more than it paid out.</>
            : 'No money has entered the economy yet.'}
      </p>
    </>
  );
}

function HomeSkeleton() {
  return (
    <div aria-busy="true" aria-label="Loading" className="flex flex-col gap-8 lg:grid lg:grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)] lg:gap-10">
      <div className="flex flex-col gap-4">
        <Skeleton className="h-4 w-20" />
        <Skeleton className="mt-3 h-14 w-56" />
        <Skeleton className="h-12 w-full rounded-md" />
        <Skeleton className="h-24 w-full rounded-lg" />
      </div>
      <div className="flex flex-col gap-3">
        <Skeleton className="h-4 w-16" />
        {[0, 1, 2, 3, 4].map((i) => <Skeleton key={i} className="h-12 w-full rounded-md" />)}
      </div>
    </div>
  );
}
