import { useCallback, useEffect, useState } from 'react';
import { useSearchParams } from 'react-router';
import { ChevronRight, Plus } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, EmptyState, ErrorText, Money, PageHeader, SkeletonRows, Status } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { allowanceText } from './allowance.js';
import InviteModal from './InviteModal.jsx';
import KidDetail from './KidDetail.jsx';

export default function KidsPage() {
  const { familyId, version } = useFamily();
  const [kids, setKids] = useState(null);
  const [error, setError] = useState(null);
  const [inviting, setInviting] = useState(false);
  // ?kid=<membership id> opens that kid (linked from Home).
  const [params, setParams] = useSearchParams();
  const openId = params.get('kid');
  const setOpenId = (id) => setParams(id ? { kid: id } : {}, { replace: true });

  const load = useCallback(() => rpc('kids', { family_id: familyId }).then((r) => setKids(r.kids), setError), [familyId]);
  useEffect(() => { load(); }, [load, version]);

  const open = kids?.find((k) => k.membership_id === openId);

  return (
    <div className="flex flex-col gap-6">
      <PageHeader title="Kids" subtitle="Allowances, limits, sign-in and investing controls for each kid."
        action={<Button onClick={() => setInviting(true)}><Plus className="size-4" /> Add a kid</Button>} />
      <ErrorText error={error} />
      {!kids ? (!error && <SkeletonRows rows={3} />) : kids.length === 0 ? (
        <div className="rounded-lg border border-line bg-surface">
          <EmptyState pose="waving" title="No kids yet" body="Show them an invite code. They pick their own name, handle and PIN.">
            <Button onClick={() => setInviting(true)}><Plus className="size-4" /> Add a kid</Button>
          </EmptyState>
        </div>
      ) : (
        <div className="overflow-hidden rounded-lg border border-line bg-surface">
          <div className="hidden grid-cols-[minmax(0,1.6fr)_1fr_1fr_minmax(0,1.6fr)_20px] gap-4 border-b border-line px-5 py-2.5 text-[12px] font-semibold text-muted md:grid">
            <span>Kid</span><span className="text-right">Cash</span><span className="text-right">Savings</span><span>Allowance</span><span />
          </div>
          <ul className="divide-y divide-line">
            {kids.map((k) => {
              const locked = k.pin_locked_until && new Date(k.pin_locked_until) > new Date();
              return (
                <li key={k.membership_id}>
                  <button type="button" onClick={() => setOpenId(k.membership_id)}
                    className="grid w-full grid-cols-[minmax(0,1fr)_auto] items-center gap-x-4 gap-y-1 px-5 py-3.5 text-left transition-colors hover:bg-surface-2 md:grid-cols-[minmax(0,1.6fr)_1fr_1fr_minmax(0,1.6fr)_20px]">
                    <span className="flex min-w-0 items-center gap-3">
                      <Avatar name={k.display_name} size={36} />
                      <span className="min-w-0">
                        <span className="block truncate text-[15px] font-semibold">{k.display_name}</span>
                        <span className="flex flex-wrap items-center gap-x-2.5 text-[13px] text-muted">
                          ${k.handle}
                          {k.frozen && <Status tone="warn">Frozen</Status>}
                          {locked && <Status tone="loss">PIN locked</Status>}
                          {!k.has_pin && <Status tone="caramel">No PIN yet</Status>}
                        </span>
                      </span>
                    </span>
                    <span className="text-right md:block">
                      <Money cents={k.cash_cents} className="text-[15px] font-semibold" />
                      <span className="block text-[12px] text-muted md:hidden"><Money cents={k.savings_cents} /> saved</span>
                    </span>
                    <Money cents={k.savings_cents} className="hidden text-right text-[15px] md:block" />
                    <span className="col-span-2 truncate pl-12 text-[13px] text-muted md:col-span-1 md:pl-0 md:text-[14px] md:text-ink-2">
                      {k.allowance ? allowanceText(k.allowance) : 'No allowance'}
                    </span>
                    <ChevronRight className="hidden size-4 text-muted md:block" />
                  </button>
                </li>
              );
            })}
          </ul>
        </div>
      )}
      {inviting && <InviteModal fixedKind="kid" onClose={() => { setInviting(false); load(); }} />}
      {open && <KidDetail kid={open} onClose={() => setOpenId(null)} onChanged={load} />}
    </div>
  );
}
