import { useCallback, useEffect, useState } from 'react';
import { CalendarDays, ChevronRight, Lock, Plus, Snowflake } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, Card, EmptyState, ErrorText, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { getCached, setCached } from '../../lib/cache.js';
import { formatMoney } from '../../lib/money.js';
import { allowanceText } from './allowance.js';
import InviteModal from './InviteModal.jsx';
import KidDetail from './KidDetail.jsx';

export default function KidsPage() {
  const { familyId, versions } = useFamily();
  const cacheKey = familyId ? `kids:${familyId}` : null;
  const cached = cacheKey ? getCached(cacheKey) : undefined;
  const [state, setState] = useState(() => (cached ? { familyId, kids: cached } : { familyId, kids: null }));
  const [error, setError] = useState(null);
  const [inviting, setInviting] = useState(false);
  const [openId, setOpenId] = useState(null);

  const kids = state.familyId === familyId ? state.kids : (cached ?? null);

  const load = useCallback(() => rpc('kids', { family_id: familyId }).then((r) => {
    if (cacheKey) setCached(cacheKey, r.kids);
    setState({ familyId, kids: r.kids });
    setError(null);
  }, setError), [familyId, cacheKey]);
  useEffect(() => { load(); }, [load, versions.home]);

  const open = kids?.find((k) => k.membership_id === openId);

  return (
    <div className="flex flex-col gap-6">
      <div className="flex items-center justify-between gap-4">
        <h1 className="display text-[34px] lg:text-[40px]">Kids</h1>
        <Button onClick={() => setInviting(true)}><Plus className="size-5" /> Add a kid</Button>
      </div>
      <ErrorText error={error} />
      {!kids ? (!error && <div className="grid place-items-center py-24"><Spinner /></div>) : kids.length === 0 ? (
        <Card><EmptyState pose="waving" title="No kids yet" body="Show them an invite code. They set up their own name, handle and PIN."><Button onClick={() => setInviting(true)}>Add a kid</Button></EmptyState></Card>
      ) : (
        <div className="grid gap-4 sm:grid-cols-2">
          {kids.map((k) => (
            <button key={k.membership_id} type="button" onClick={() => setOpenId(k.membership_id)}
              className="animate-rise flex flex-col gap-4 rounded-card bg-surface p-5 text-left transition hover:bg-[#1b2030]">
              <div className="flex items-center gap-3">
                <Avatar name={k.display_name} size={48} />
                <div className="min-w-0 flex-1">
                  <p className="truncate text-[18px] font-semibold">{k.display_name}</p>
                  <p className="text-[14px] text-muted">${k.handle}</p>
                </div>
                <ChevronRight className="size-5 text-muted" />
              </div>
              <div className="grid grid-cols-2 gap-3">
                <Stat label="Cash" value={formatMoney(k.cash_cents)} />
                <Stat label="Savings" value={formatMoney(k.savings_cents)} />
              </div>
              <div className="flex flex-wrap gap-2 text-[13px] font-semibold">
                {k.allowance && <Chip icon={CalendarDays}>{allowanceText(k.allowance)}</Chip>}
                {k.frozen && <Chip icon={Snowflake} tone="text-accent-text">Frozen</Chip>}
                {k.pin_locked_until && new Date(k.pin_locked_until) > new Date() && <Chip icon={Lock} tone="text-loss">PIN locked</Chip>}
                {!k.has_pin && <Chip icon={Lock} tone="text-caramel">No PIN yet</Chip>}
              </div>
            </button>
          ))}
        </div>
      )}
      {inviting && <InviteModal fixedKind="kid" onClose={() => { setInviting(false); load(); }} />}
      {open && <KidDetail kid={open} onClose={() => setOpenId(null)} onChanged={load} />}
    </div>
  );
}

function Stat({ label, value }) {
  return (
    <div className="rounded-field bg-surface-2 px-4 py-3">
      <p className="text-[13px] text-muted">{label}</p>
      <p className="text-[20px] font-semibold tabular-nums">{value}</p>
    </div>
  );
}

function Chip({ icon: Icon, tone = 'text-muted', children }) {
  return <span className={`inline-flex items-center gap-1.5 rounded-full bg-surface-2 px-3 py-1 ${tone}`}><Icon className="size-3.5" />{children}</span>;
}
