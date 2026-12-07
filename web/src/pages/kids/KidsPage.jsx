import { useCallback, useEffect, useState } from 'react';
import { CalendarDays, ChevronRight, Lock, Plus, Snowflake } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, Card, EmptyState, ErrorText, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { allowanceText } from './allowance.js';
import InviteModal from './InviteModal.jsx';
import KidDetail from './KidDetail.jsx';

export default function KidsPage() {
  const { familyId, version } = useFamily();
  const [kids, setKids] = useState(null);
  const [error, setError] = useState(null);
  const [inviting, setInviting] = useState(false);
  const [openId, setOpenId] = useState(null);

  const load = useCallback(() => rpc('kids', { family_id: familyId }).then((r) => setKids(r.kids), setError), [familyId]);
  useEffect(() => { load(); }, [load, version]);

  const open = kids?.find((k) => k.membership_id === openId);

  return (
    <div className="flex flex-col gap-6">
      <header className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="display text-[32px] lg:text-[36px]">Kids</h1>
          <p className="mt-1 text-[14px] text-muted">Allowances, spending limits, investing caps and sign-in codes.</p>
        </div>
        <Button onClick={() => setInviting(true)}><Plus className="size-4" /> Add a kid</Button>
      </header>
      <ErrorText error={error} />

      {!kids ? (!error && <div className="grid place-items-center py-24"><Spinner /></div>) : kids.length === 0 ? (
        <Card>
          <EmptyState pose="waving" title="No kids yet" body="Show them an invite code. They set up their own name, handle and PIN.">
            <Button onClick={() => setInviting(true)}>Add a kid</Button>
          </EmptyState>
        </Card>
      ) : (
        <div className="grid gap-4 sm:grid-cols-2">
          {kids.map((k) => {
            const locked = k.pin_locked_until && new Date(k.pin_locked_until) > new Date();
            const hasMeta = k.allowance || k.frozen || locked || !k.has_pin;
            return (
              <button
                key={k.membership_id}
                type="button"
                onClick={() => setOpenId(k.membership_id)}
                className="group animate-rise flex flex-col overflow-hidden rounded-card border border-line bg-surface text-left transition hover:border-line-strong"
              >
                <div className="flex items-center gap-3.5 px-5 py-4">
                  <Avatar name={k.display_name} size={44} />
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-[17px] font-semibold text-ink">{k.display_name}</p>
                    <p className="text-[13px] text-muted">${k.handle}</p>
                  </div>
                  <ChevronRight className="size-4 text-muted transition-transform group-hover:translate-x-0.5 group-hover:text-ink" />
                </div>

                <div className="grid grid-cols-2 divide-x divide-divider border-t border-divider bg-bg/35">
                  <Stat label="Cash" value={formatMoney(k.cash_cents)} />
                  <Stat label="Savings" value={formatMoney(k.savings_cents)} />
                </div>

                {hasMeta && (
                  <div className="flex flex-wrap items-center gap-x-4 gap-y-1.5 border-t border-divider px-5 py-3 text-[13px] font-medium">
                    {k.allowance && <Meta icon={CalendarDays}>{allowanceText(k.allowance)}</Meta>}
                    {k.frozen && <Meta icon={Snowflake} tone="text-caramel">Frozen</Meta>}
                    {locked && <Meta icon={Lock} tone="text-loss">PIN locked</Meta>}
                    {!k.has_pin && <Meta icon={Lock} tone="text-caramel">No PIN yet</Meta>}
                  </div>
                )}
              </button>
            );
          })}
        </div>
      )}

      {inviting && <InviteModal fixedKind="kid" onClose={() => { setInviting(false); load(); }} />}
      {open && <KidDetail kid={open} onClose={() => setOpenId(null)} onChanged={load} />}
    </div>
  );
}

function Stat({ label, value }) {
  return (
    <div className="px-5 py-3.5">
      <p className="text-[12px] font-medium text-muted">{label}</p>
      <p className="mt-0.5 text-[20px] font-semibold tracking-[-0.02em] tabular-nums text-ink">{value}</p>
    </div>
  );
}

function Meta({ icon: Icon, tone = 'text-muted', children }) {
  return <span className={`inline-flex items-center gap-1.5 ${tone}`}><Icon className="size-3.5 shrink-0" />{children}</span>;
}
