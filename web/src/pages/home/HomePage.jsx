import { Suspense, lazy, useState } from 'react';
import { Link } from 'react-router';
import { ArrowDownLeft, ArrowUpRight, CircleMinus, Infinity as InfinityIcon, Landmark, ScanLine, Snowflake, TrendingUp } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Card, ErrorText, Spinner, pillClass } from '../../components/ui.jsx';
import { AnimatedMoney } from '../../components/Motion.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import BalanceGlow from '../../components/BalanceGlow.jsx';
import { rpc } from '../../lib/api.js';
import { prefetchRoute } from '../../lib/routes.js';
import { formatMoney, signedMoney } from '../../lib/money.js';
import ActivityList from './ActivityList.jsx';
import RequestsSection from './RequestsSection.jsx';

const PayCodeModal = lazy(() => import('../store/PayCodeModal.jsx'));
const MoneyFlow = lazy(() => import('./MoneyFlow.jsx'));
const SavingsModal = lazy(() => import('./SavingsModal.jsx'));

export default function HomePage() {
  const { home, activity, activityHasMore, loadMoreActivity, isParent, familyId } = useFamily();
  const askPin = usePin();
  const [payCode, setPayCode] = useState(null);
  const [payCodeError, setPayCodeError] = useState(null);
  const [flow, setFlow] = useState(null); // pay | send | request | charge
  const [savings, setSavings] = useState(false);
  // A QR pay code for the register (PIN first). Returns the new code, or null if canceled.
  async function newPayCode() {
    const code = await askPin((pin) => rpc('create_pay_code', { family_id: familyId, pin }),
      { subtitle: 'Show a code to pay at the store' });
    if (code) setPayCode(code);
    return code;
  }

  if (!home) return <div className="grid place-items-center py-24"><Spinner /></div>;

  const actions = isParent
    ? [['send', 'Send', ArrowUpRight], ['charge', 'Charge', CircleMinus]]
    : [['pay', 'Pay', ArrowUpRight], ['request', 'Request', ArrowDownLeft]];

  return (
    <div className="flex flex-col gap-5 lg:grid lg:grid-cols-[minmax(0,1fr)_minmax(0,1.15fr)] lg:items-start lg:gap-6">
      <div className="flex flex-col gap-5 lg:sticky lg:top-10">
        <p className="text-[15px] text-muted">Hi, {home.me.display_name}</p>
        {isParent ? <ParentBalance home={home} /> : <KidBalance home={home} onSavings={() => setSavings(true)} />}
        <div className="grid grid-cols-2 gap-3">
          {actions.map(([mode, label, Icon]) => (
            <button key={mode} type="button" onClick={() => setFlow(mode)} disabled={!isParent && home.me.frozen && mode === 'pay'}
              className={pillClass('primary', 'h-14 text-[17px]')}>
              <Icon className="size-5" /> {label}
            </button>
          ))}
        </div>
        {!isParent && (
          <button type="button" disabled={home.me.frozen}
            onClick={() => { setPayCodeError(null); newPayCode().catch(setPayCodeError); }}
            className={pillClass('ghost', '-mt-2 bg-surface hover:bg-surface-2 disabled:text-muted')}>
            <ScanLine className="size-5" /> Pay at the store
          </button>
        )}
        <ErrorText error={payCodeError} />
        {!isParent && home.me.daily_send_limit_cents != null && (
          <p className="text-center text-[14px] text-muted">
            Sent today: {formatMoney(home.me.sent_today_cents ?? 0)} of {formatMoney(home.me.daily_send_limit_cents)}
          </p>
        )}
      </div>
      <div className="flex flex-col gap-5">
        <RequestsSection />
        <ActivityList items={activity} isParent={isParent} hasMore={activityHasMore} onMore={loadMoreActivity} />
      </div>
      <Suspense fallback={null}>
        {flow && <MoneyFlow mode={flow} onClose={() => setFlow(null)} />}
        {savings && <SavingsModal onClose={() => setSavings(false)} />}
        {payCode && <PayCodeModal code={payCode} onNewCode={newPayCode} onClose={() => setPayCode(null)} />}
      </Suspense>
    </div>
  );
}

function KidBalance({ home, onSavings }) {
  const { cash_cents: cash = 0, savings_cents: saved = 0, week_change_cents: week } = home.balances;
  return (
    <>
      <Card className="motion-rise relative isolate overflow-hidden p-6">
        <BalanceGlow value={cash} />
        <p className="section-label text-white/70">Cash</p>
        <p className="display mt-2 text-[56px] sm:text-[64px]"><AnimatedMoney cents={cash} splitCents /></p>
        {week != null && week !== 0 && (
          <p className={`mt-1 text-[15px] font-semibold ${week > 0 ? 'text-gain' : 'text-loss'}`}>{signedMoney(week)} this week</p>
        )}
        {home.me.frozen && (
          <p className="mt-3 inline-flex items-center gap-2 rounded-full bg-white/10 px-3 py-1 text-[14px] font-semibold">
            <Snowflake className="size-4" /> Wallet frozen by a parent
          </p>
        )}
      </Card>
      <button type="button" onClick={onSavings}
        style={{ animationDelay: '60ms' }}
        className="motion-rise flex items-center gap-4 rounded-tile bg-surface p-4 text-left ring-1 ring-inset ring-edge transition hover:bg-surface-2 active:scale-[0.985]">
        <span className="grid size-11 place-items-center rounded-full bg-accent/20 text-accent-text"><Landmark className="size-5" /></span>
        <span className="flex-1">
          <span className="block text-[14px] text-muted">Savings</span>
          <span className="block text-[20px] font-semibold"><AnimatedMoney cents={saved} /></span>
        </span>
        <span className="text-[14px] font-semibold text-accent-text">Move</span>
      </button>
      {home.investing && <InvestingCard investing={home.investing} />}
    </>
  );
}

/** The kid's positions value and today's change; opens the trading desk. */
function InvestingCard({ investing }) {
  const change = investing.day_change_cents ?? 0;
  return (
    <Link to="/invest" onPointerEnter={() => prefetchRoute('/invest')} onFocus={() => prefetchRoute('/invest')} style={{ animationDelay: '100ms' }}
      className="motion-rise -mt-2 flex items-center gap-4 rounded-tile bg-surface p-4 ring-1 ring-inset ring-edge transition hover:bg-surface-2 active:scale-[0.985]">
      <span className="grid size-11 place-items-center rounded-full bg-accent/20 text-accent-text"><TrendingUp className="size-5" /></span>
      <span className="flex-1">
        <span className="block text-[14px] text-muted">Investing</span>
        <span className="block text-[20px] font-semibold"><AnimatedMoney cents={investing.value_cents} /></span>
      </span>
      {change !== 0 && (
        <span className={`text-[14px] font-semibold tabular-nums ${change > 0 ? 'text-gain' : 'text-loss'}`}>{signedMoney(change)} today</span>
      )}
    </Link>
  );
}

function ParentBalance({ home }) {
  const printed = -(home.balances.treasury_cents ?? 0);
  return (
    <Card className="motion-rise relative isolate overflow-hidden p-6">
      <BalanceGlow value={printed} />
      <p className="section-label text-white/70">Family bank</p>
      <p className="mt-1 flex items-center gap-3" aria-label="Unlimited">
        <InfinityIcon className="size-16 sm:size-20" strokeWidth={2.4} />
      </p>
      <p className="mt-1 text-[15px] text-white/80">
        {printed > 0 ? <>You&rsquo;ve printed <AnimatedMoney cents={printed} className="font-semibold" /> so far.</>
          : printed < 0 ? <>The bank is up <AnimatedMoney cents={-printed} className="font-semibold" />.</>
            : 'No money printed yet.'}
      </p>
    </Card>
  );
}
