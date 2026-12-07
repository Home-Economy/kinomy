import { useState } from 'react';
import { Link } from 'react-router';
import {
  ArrowDownLeft, ArrowUpRight, ChevronRight, CircleMinus,
  Infinity as InfinityIcon, Landmark, ScanLine, Snowflake, TrendingUp,
} from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { ErrorText, Spinner } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { rpc } from '../../lib/api.js';
import PayCodeModal from '../store/PayCodeModal.jsx';
import { formatMoney, formatRate, signedMoney } from '../../lib/money.js';
import ActivityList from './ActivityList.jsx';
import MoneyFlow from './MoneyFlow.jsx';
import RequestsSection from './RequestsSection.jsx';
import SavingsModal from './SavingsModal.jsx';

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

  return (
    <div className="flex flex-col gap-6 lg:grid lg:grid-cols-[minmax(0,380px)_minmax(0,1fr)] lg:items-start lg:gap-7">
      <div className="flex flex-col gap-4 lg:sticky lg:top-10">
        <p className="text-[14px] text-muted">
          Hi, <span className="font-medium text-ink">{home.me.display_name}</span>
        </p>

        {isParent ? (
          <ParentAccount home={home} onAction={setFlow} />
        ) : (
          <KidAccount
            home={home}
            onAction={setFlow}
            onSavings={() => setSavings(true)}
            onPayCode={() => { setPayCodeError(null); newPayCode().catch(setPayCodeError); }}
          />
        )}

        <ErrorText error={payCodeError} />

        {!isParent && home.me.daily_send_limit_cents != null && (
          <SendLimitBar sent={home.me.sent_today_cents ?? 0} limit={home.me.daily_send_limit_cents} />
        )}
      </div>

      <div className="flex flex-col gap-5">
        <RequestsSection />
        <ActivityList items={activity} isParent={isParent} hasMore={activityHasMore} onMore={loadMoreActivity} />
      </div>

      {flow && <MoneyFlow mode={flow} onClose={() => setFlow(null)} />}
      {savings && <SavingsModal onClose={() => setSavings(false)} />}
      {payCode && <PayCodeModal code={payCode} onNewCode={newPayCode} onClose={() => setPayCode(null)} />}
    </div>
  );
}

function KidAccount({ home, onAction, onSavings, onPayCode }) {
  const { cash_cents: cash = 0, savings_cents: saved = 0, week_change_cents: week } = home.balances;
  const rate = home.family?.savings_rate_bps;
  const frozen = home.me.frozen;

  return (
    <section className="overflow-hidden rounded-card border border-line bg-surface">
      <div className="p-6">
        <div className="flex items-center justify-between gap-3">
          <p className="section-label">Cash</p>
          {frozen && (
            <span className="inline-flex items-center gap-1.5 rounded-field border border-caramel/30 bg-caramel/10 px-2.5 py-0.5 text-[12px] font-semibold text-caramel">
              <Snowflake className="size-3.5" /> Frozen
            </span>
          )}
        </div>

        <p className="display mt-2 text-[48px] tracking-[-0.035em] tabular-nums sm:text-[56px]">
          {formatMoney(cash)}
        </p>

        {week != null && week !== 0 && (
          <p className={`mt-1.5 text-[14px] font-medium tabular-nums ${week > 0 ? 'text-gain' : 'text-loss'}`}>
            {signedMoney(week)} this week
          </p>
        )}

        <div className="mt-6 grid grid-cols-2 gap-2.5">
          <button
            type="button"
            onClick={() => onAction('pay')}
            disabled={frozen}
            className="flex min-h-[44px] items-center justify-center gap-2 rounded-field bg-accent px-4 py-2 text-[15px] font-semibold text-white transition hover:bg-accent-hover active:scale-[0.99] disabled:bg-surface-2 disabled:text-muted"
          >
            <ArrowUpRight className="size-4" /> Pay
          </button>
          <button
            type="button"
            onClick={() => onAction('request')}
            className="flex min-h-[44px] items-center justify-center gap-2 rounded-field border border-line-strong bg-surface-2 px-4 py-2 text-[15px] font-semibold text-ink transition hover:bg-surface-3 active:scale-[0.99]"
          >
            <ArrowDownLeft className="size-4" /> Request
          </button>
        </div>

        <button
          type="button"
          disabled={frozen}
          onClick={onPayCode}
          className="mt-2.5 flex min-h-[42px] w-full items-center justify-center gap-2 rounded-field border border-line bg-bg/50 px-4 py-2 text-[14px] font-semibold text-ink/90 transition hover:border-line-strong hover:bg-surface-2 active:scale-[0.99] disabled:text-muted"
        >
          <ScanLine className="size-4 text-muted" /> Pay at the store
        </button>
      </div>

      <div className={`border-t border-divider ${home.investing ? 'grid grid-cols-2 divide-x divide-divider' : ''}`}>
        <button
          type="button"
          onClick={onSavings}
          className="group flex w-full flex-col gap-1 px-5 py-4 text-left transition hover:bg-surface-2/60"
        >
          <span className="flex items-center justify-between gap-2 text-[13px] font-medium text-muted">
            <span className="inline-flex items-center gap-1.5">
              <Landmark className="size-3.5" /> Savings
            </span>
            <ChevronRight className="size-3.5 text-muted/70 transition-transform group-hover:translate-x-0.5" />
          </span>
          <span className="text-[20px] font-semibold tracking-[-0.02em] tabular-nums text-ink">
            {formatMoney(saved)}
          </span>
          <span className="text-[12px] text-muted">
            {rate ? `${formatRate(rate)} a year` : 'Move cash'}
          </span>
        </button>

        {home.investing && <InvestingTile investing={home.investing} />}
      </div>
    </section>
  );
}

/** The kid's positions value and today's change; opens the trading desk. */
function InvestingTile({ investing }) {
  const change = investing.day_change_cents ?? 0;
  return (
    <Link
      to="/invest"
      className="group flex flex-col gap-1 px-5 py-4 text-left transition hover:bg-surface-2/60"
    >
      <span className="flex items-center justify-between gap-2 text-[13px] font-medium text-muted">
        <span className="inline-flex items-center gap-1.5">
          <TrendingUp className="size-3.5" /> Investing
        </span>
        <ChevronRight className="size-3.5 text-muted/70 transition-transform group-hover:translate-x-0.5" />
      </span>
      <span className="text-[20px] font-semibold tracking-[-0.02em] tabular-nums text-ink">
        {formatMoney(investing.value_cents)}
      </span>
      <span className={`text-[12px] font-medium tabular-nums ${change > 0 ? 'text-gain' : change < 0 ? 'text-loss' : 'text-muted'}`}>
        {change !== 0 ? `${signedMoney(change)} today` : 'Open desk'}
      </span>
    </Link>
  );
}

function SendLimitBar({ sent, limit }) {
  const pct = limit > 0 ? Math.min(100, Math.round((sent / limit) * 100)) : 0;
  return (
    <div className="rounded-tile border border-line bg-surface px-4 py-3">
      <div className="flex items-baseline justify-between gap-2 text-[13px]">
        <span className="text-muted">Daily sending limit</span>
        <span className="font-medium tabular-nums text-ink">
          {formatMoney(sent)} <span className="text-muted">/ {formatMoney(limit)}</span>
        </span>
      </div>
      <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-surface-2">
        <div
          className={`h-full rounded-full transition-[width] ${pct >= 90 ? 'bg-caramel' : 'bg-accent'}`}
          style={{ width: `${pct}%` }}
        />
      </div>
    </div>
  );
}

function ParentAccount({ home, onAction }) {
  const printed = -(home.balances.treasury_cents ?? 0);
  return (
    <section className="overflow-hidden rounded-card border border-line bg-surface">
      <div className="p-6">
        <p className="section-label">Family bank</p>
        <div className="mt-2 flex items-baseline gap-3" aria-label="Unlimited">
          <InfinityIcon className="size-12 self-center text-ink sm:size-14" strokeWidth={2.2} />
          <span className="text-[15px] font-medium text-muted">Unlimited</span>
        </div>

        <div className="mt-6 grid grid-cols-2 gap-2.5">
          <button
            type="button"
            onClick={() => onAction('send')}
            className="flex min-h-[44px] items-center justify-center gap-2 rounded-field bg-accent px-4 py-2 text-[15px] font-semibold text-white transition hover:bg-accent-hover active:scale-[0.99]"
          >
            <ArrowUpRight className="size-4" /> Send
          </button>
          <button
            type="button"
            onClick={() => onAction('charge')}
            className="flex min-h-[44px] items-center justify-center gap-2 rounded-field border border-line-strong bg-surface-2 px-4 py-2 text-[15px] font-semibold text-ink transition hover:bg-surface-3 active:scale-[0.99]"
          >
            <CircleMinus className="size-4" /> Charge
          </button>
        </div>
      </div>

      <div className="flex items-center justify-between gap-3 border-t border-divider bg-bg/40 px-6 py-3.5 text-[14px]">
        {printed > 0 ? (
          <>
            <span className="text-muted">Printed so far</span>
            <span className="font-semibold tabular-nums text-ink">{formatMoney(printed)}</span>
          </>
        ) : printed < 0 ? (
          <>
            <span className="text-muted">Bank net</span>
            <span className="font-semibold tabular-nums text-gain">+{formatMoney(-printed)}</span>
          </>
        ) : (
          <span className="text-muted">No money printed yet.</span>
        )}
      </div>
    </section>
  );
}
