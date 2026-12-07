import { useState } from 'react';
import { useClerk } from '@clerk/react';
import { ChevronRight, KeyRound, LogOut, UserCog, UserPlus } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, Card, ErrorText, Field, TextInput } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { formatRate } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import InviteModal from '../kids/InviteModal.jsx';
import ChangePinModal from './ChangePinModal.jsx';

export default function SettingsPage() {
  const { home, current, isParent, signOut } = useFamily();
  const clerk = useClerk();
  const [modal, setModal] = useState(null); // pin | invite

  return (
    <div className="flex flex-col gap-6">
      <h1 className="display text-[32px] lg:text-[36px]">Settings</h1>
      <Card className="flex items-center gap-4">
        <Avatar name={current.display_name} size={50} />
        <div className="flex-1">
          <p className="text-[18px] font-semibold">{current.display_name}</p>
          <p className="text-[14px] text-muted">${current.handle} · {isParent ? 'Parent' : 'Kid'} in {current.family_name}</p>
        </div>
      </Card>

      {isParent && home && <FamilySettings family={home.family} />}

      <Card className="overflow-hidden p-0">
        <div className="border-b border-divider px-5 py-3.5">
          <h2 className="section-label">You</h2>
        </div>
        <div className="divide-y divide-divider px-3 py-1">
          <Item icon={KeyRound} label="Change PIN" hint={`Your PIN in ${current.family_name}`} onClick={() => setModal('pin')} />
          {isParent && <Item icon={UserPlus} label="Invite a parent" hint="They get the same unlimited family bank" onClick={() => setModal('invite')} />}
          <Item icon={UserCog} label="Account" hint="Sign-in methods, password and devices" onClick={() => clerk.openUserProfile()} />
          <Item icon={LogOut} label="Sign out" onClick={signOut} />
        </div>
      </Card>

      <p className="text-center text-[13px] text-muted">kinomy uses pretend money only. Nothing here is real money.</p>

      {modal === 'pin' && <ChangePinModal onClose={() => setModal(null)} />}
      {modal === 'invite' && <InviteModal fixedKind="parent" onClose={() => setModal(null)} />}
    </div>
  );
}

function Item({ icon: Icon, label, hint, onClick }) {
  return (
    <button type="button" onClick={onClick} className="group flex w-full items-center gap-3.5 rounded-field px-2 py-3 text-left transition hover:bg-surface-2/70">
      <span className="grid size-[38px] shrink-0 place-items-center rounded-field border border-line bg-surface-2 text-muted group-hover:text-ink"><Icon className="size-[17px]" /></span>
      <span className="min-w-0 flex-1">
        <span className="block text-[15px] font-semibold text-ink">{label}</span>
        {hint && <span className="block text-[13px] text-muted">{hint}</span>}
      </span>
      <ChevronRight className="size-4 shrink-0 text-muted transition-transform group-hover:translate-x-0.5 group-hover:text-ink" />
    </button>
  );
}

const ZONES = typeof Intl.supportedValuesOf === 'function' ? Intl.supportedValuesOf('timeZone') : [];

function FamilySettings({ family }) {
  const { familyId, refresh, bootstrap } = useFamily();
  const [name, setName] = useState(family.name);
  const [timezone, setTimezone] = useState(family.timezone);
  const [rate, setRate] = useState(String(family.savings_rate_bps / 100));
  const { run, busy, error } = useAction();
  const [saved, setSaved] = useState(false);
  const bps = Math.round(Number(rate) * 100);
  const validRate = rate !== '' && Number.isFinite(bps) && bps >= 0 && bps <= 10000;
  const changed = name.trim() !== family.name || timezone !== family.timezone || bps !== family.savings_rate_bps;

  function save(e) {
    e.preventDefault();
    run(async () => {
      await rpc('update_family', { family_id: familyId, name: name.trim(), timezone, savings_rate_bps: bps });
      setSaved(true);
      setTimeout(() => setSaved(false), 2000);
      if (name.trim() !== family.name) bootstrap(familyId); else refresh();
    });
  }

  return (
    <Card>
      <form onSubmit={save} className="flex flex-col gap-5">
        <h2 className="section-label">Family</h2>
        <TextInput label="Family name" value={name} onChange={(e) => setName(e.target.value)} maxLength={60} />
        <Field label="Savings interest (yearly)" hint={`Now ${formatRate(family.savings_rate_bps)}. Calculated daily, paid on the 1st of each month.`}>
          <div className="field flex items-center gap-1 focus-within:ring-2">
            <input inputMode="decimal" value={rate} onChange={(e) => setRate(e.target.value.replace(/[^\d.]/g, ''))} className="w-full bg-transparent outline-none tabular-nums" />
            <span className="text-muted">%</span>
          </div>
        </Field>
        <Field label="Time zone" hint="Chores, allowance and interest run on this clock.">
          <select className="field" value={timezone} onChange={(e) => setTimezone(e.target.value)}>
            {(ZONES.includes(timezone) ? ZONES : [timezone, ...ZONES]).map((z) => <option key={z} value={z}>{z}</option>)}
          </select>
        </Field>
        <ErrorText error={error} />
        <Button type="submit" busy={busy} disabled={!changed || !name.trim() || !validRate}>{saved ? 'Saved' : 'Save'}</Button>
      </form>
    </Card>
  );
}
