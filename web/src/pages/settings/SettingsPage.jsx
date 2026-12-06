import { useState } from 'react';
import { useClerk } from '@clerk/react';
import { ChevronRight, KeyRound, LogOut, UserCog, UserPlus } from 'lucide-react';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { Avatar, Button, ErrorText, Field, PageHeader, Section, Segmented, TextInput } from '../../components/ui.jsx';
import { getAppearance, setAppearance } from '../../lib/appearance.js';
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
    <div className="flex max-w-[640px] flex-col gap-8">
      <PageHeader title="Settings" />
      <div className="flex items-center gap-4">
        <Avatar name={current.display_name} size={52} />
        <div className="min-w-0">
          <p className="truncate text-[18px] font-semibold">{current.display_name}</p>
          <p className="truncate text-[14px] text-muted">${current.handle} · {isParent ? 'Parent' : 'Teen'} in the {current.family_name} family</p>
        </div>
      </div>

      <Section title="Security" boxed>
        <ul className="divide-y divide-line px-2 pb-2">
          <Item icon={KeyRound} label="Change PIN" hint={`The PIN you use in the ${current.family_name} family`} onClick={() => setModal('pin')} />
          <Item icon={UserCog} label="Account" hint="Sign-in methods, password and devices" onClick={() => clerk.openUserProfile()} />
        </ul>
      </Section>

      <Appearance />

      {isParent && home && <FamilySettings family={home.family} onInvite={() => setModal('invite')} />}

      <Section boxed>
        <ul className="px-2 py-2">
          <Item icon={LogOut} label="Sign out" onClick={signOut} danger />
        </ul>
      </Section>

      <p className="text-[13px] text-muted">kinomy uses simulated money only. Nothing here is, or can become, real money.</p>

      {modal === 'pin' && <ChangePinModal onClose={() => setModal(null)} />}
      {modal === 'invite' && <InviteModal fixedKind="parent" onClose={() => setModal(null)} />}
    </div>
  );
}

function Appearance() {
  const [value, setValue] = useState(getAppearance);
  return (
    <Section title="Appearance" boxed>
      <div className="flex flex-col gap-2 px-5 pt-1 pb-5">
        <Segmented label="Theme" value={value} onChange={(v) => { setValue(v); setAppearance(v); }}
          options={[['night', 'Night'], ['paper', 'Paper'], ['system', 'Match device']]} />
        <p className="text-[13px] text-muted">Saved on this device.</p>
      </div>
    </Section>
  );
}

function Item({ icon: Icon, label, hint, onClick, danger }) {
  return (
    <li>
      <button type="button" onClick={onClick}
        className={`flex w-full items-center gap-3 rounded-md px-3 py-3 text-left transition-colors hover:bg-surface-2 ${danger ? 'text-loss' : ''}`}>
        <Icon className={`size-5 shrink-0 ${danger ? '' : 'text-ink-2'}`} />
        <span className="min-w-0 flex-1">
          <span className="block text-[15px] font-semibold">{label}</span>
          {hint && <span className="block text-[13px] text-muted">{hint}</span>}
        </span>
        {!danger && <ChevronRight className="size-4 text-muted" />}
      </button>
    </li>
  );
}

const ZONES = typeof Intl.supportedValuesOf === 'function' ? Intl.supportedValuesOf('timeZone') : [];

function FamilySettings({ family, onInvite }) {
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
    <Section title="Family and money rules" boxed>
      <form onSubmit={save} className="flex flex-col gap-5 px-5 pt-2 pb-5">
        <TextInput label="Family name" value={name} onChange={(e) => setName(e.target.value)} maxLength={60} />
        <Field label="Savings interest (yearly)" hint={`Now ${formatRate(family.savings_rate_bps)}. Worked out daily on each kid’s savings, paid on the 1st of the month.`}>
          <div className="field flex items-center gap-1 focus-within:border-accent-text focus-within:ring-3 focus-within:ring-accent-soft">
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
        <div className="flex flex-wrap items-center justify-between gap-3">
          <Button variant="quiet" onClick={onInvite}><UserPlus className="size-4" /> Invite another parent</Button>
          <Button type="submit" busy={busy} disabled={!changed || !name.trim() || !validRate}>{saved ? 'Saved' : 'Save changes'}</Button>
        </div>
      </form>
    </Section>
  );
}
