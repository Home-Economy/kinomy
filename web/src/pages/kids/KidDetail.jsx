import { useState } from 'react';
import { KeyRound, LogOut, QrCode, RotateCcw, Trash2 } from 'lucide-react';
import { AmountInput, Avatar, Button, ErrorText, Field, Modal, Segmented, TextInput, Toggle } from '../../components/ui.jsx';
import { QrPanel } from '../../components/QrPanel.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { api, newIdempotencyKey, rpc } from '../../lib/api.js';
import { centsToInput, formatMoney, parseCents } from '../../lib/money.js';
import { WEEKDAYS, plainDate } from '../../lib/dates.js';
import { errorMessage } from '../../lib/errors.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { allowanceText } from './allowance.js';
import KidInvesting from './KidInvesting.jsx';

/** Everything a parent controls for one kid. */
export default function KidDetail({ kid, onClose, onChanged }) {
  const [panel, setPanel] = useState(null); // loginCode | password | remove
  const title = { loginCode: 'Sign-in code', password: 'New password', remove: `Remove ${kid.display_name}` }[panel];

  return (
    <Modal open onClose={panel ? () => setPanel(null) : onClose} title={title ?? kid.display_name} wide>
      {panel === 'loginCode' ? <LoginCode kid={kid} />
        : panel === 'password' ? <Password kid={kid} onDone={() => setPanel(null)} />
          : panel === 'remove' ? <Remove kid={kid} onDone={() => { onChanged(); onClose(); }} />
            : (
              <div className="flex flex-col gap-6">
                <div className="flex items-center gap-4">
                  <Avatar name={kid.display_name} size={56} />
                  <div className="flex-1">
                    <p className="text-[15px] text-muted">${kid.handle}</p>
                    <p className="text-[15px]">
                      <span className="font-semibold tabular-nums">{formatMoney(kid.cash_cents)}</span> cash ·{' '}
                      <span className="font-semibold tabular-nums">{formatMoney(kid.savings_cents)}</span> savings
                    </p>
                  </div>
                </div>
                <Allowance kid={kid} onChanged={onChanged} />
                <Controls kid={kid} onChanged={onChanged} />
                <KidInvesting kid={kid} />
                <section className="flex flex-col gap-2">
                  <h3 className="section-label">Sign-in</h3>
                  <Row icon={QrCode} label="Show a sign-in code" hint="For a new phone or after signing out" onClick={() => setPanel('loginCode')} />
                  <SignOutEverywhere kid={kid} />
                  <Row icon={KeyRound} label="Set a new password" hint="Only for kids who sign in with a username" onClick={() => setPanel('password')} />
                </section>
                <Row icon={Trash2} label={`Remove ${kid.display_name}`} hint="Their money goes back to the family bank and their data is deleted" danger onClick={() => setPanel('remove')} />
              </div>
            )}
    </Modal>
  );
}

function Row({ icon: Icon, label, hint, onClick, danger, busy }) {
  return (
    <button type="button" onClick={onClick} disabled={busy}
      className={`flex items-center gap-3 rounded-field bg-surface-2 px-4 py-3 text-left transition hover:bg-surface-3 disabled:opacity-60 ${danger ? 'text-loss' : ''}`}>
      <Icon className="size-5 shrink-0" />
      <span className="flex-1">
        <span className="block text-[15px] font-semibold">{label}</span>
        {hint && <span className="block text-[13px] text-muted">{hint}</span>}
      </span>
    </button>
  );
}

function Allowance({ kid, onChanged }) {
  const { familyId } = useFamily();
  const a = kid.allowance;
  const [editing, setEditing] = useState(false);
  const [amount, setAmount] = useState(centsToInput(a?.amount_cents));
  const [frequency, setFrequency] = useState(a?.frequency ?? 'weekly');
  const [weekday, setWeekday] = useState(a?.weekday ?? 5);
  const [day, setDay] = useState(a?.day_of_month ?? 1);
  const { run, busy, error } = useAction();
  const cents = parseCents(amount);

  const save = (e) => {
    e.preventDefault();
    run(async () => {
      await rpc('set_allowance', {
        family_id: familyId, kid_id: kid.membership_id, amount_cents: cents, frequency,
        weekday: frequency === 'monthly' ? null : Number(weekday),
        day_of_month: frequency === 'monthly' ? Number(day) : null,
      });
      setEditing(false);
      onChanged();
    });
  };
  const stop = () => run(async () => {
    await rpc('stop_allowance', { family_id: familyId, kid_id: kid.membership_id });
    setEditing(false);
    onChanged();
  });

  return (
    <section className="flex flex-col gap-3">
      <h3 className="section-label">Allowance</h3>
      {!editing ? (
        <div className="flex items-center gap-3 rounded-field bg-surface-2 px-4 py-3">
          <div className="flex-1">
            <p className="text-[15px] font-semibold">{a ? allowanceText(a) : 'No allowance'}</p>
            {a && <p className="text-[13px] text-muted">Next: {plainDate(a.next_run_on)}</p>}
          </div>
          <Button variant="ghost" className="h-9 px-3 text-[15px]" onClick={() => setEditing(true)}>{a ? 'Change' : 'Set up'}</Button>
        </div>
      ) : (
        <form onSubmit={save} className="flex flex-col gap-4 rounded-tile bg-surface-2/50 p-4">
          <AmountInput value={amount} onChange={setAmount} autoFocus />
          <Segmented label="How often" value={frequency} onChange={setFrequency}
            options={[['weekly', 'Weekly'], ['biweekly', 'Every 2 weeks'], ['monthly', 'Monthly']]} />
          {frequency === 'monthly' ? (
            <Field label="Day of the month" hint="Short months pay on their last day.">
              <select className="field" value={day} onChange={(e) => setDay(e.target.value)}>
                {Array.from({ length: 31 }, (_, i) => <option key={i + 1} value={i + 1}>{i + 1}</option>)}
              </select>
            </Field>
          ) : (
            <Field label="Day">
              <select className="field" value={weekday} onChange={(e) => setWeekday(e.target.value)}>
                {WEEKDAYS.map((w, i) => <option key={w} value={i}>{w}</option>)}
              </select>
            </Field>
          )}
          <ErrorText error={error} />
          <div className="flex flex-wrap gap-2">
            <Button type="submit" busy={busy} disabled={!(cents > 0)} className="flex-1">Save</Button>
            <Button variant="secondary" onClick={() => setEditing(false)}>Cancel</Button>
            {a && <Button variant="danger" onClick={stop}>Stop</Button>}
          </div>
        </form>
      )}
    </section>
  );
}

function Controls({ kid, onChanged }) {
  const { familyId } = useFamily();
  const [limit, setLimit] = useState(centsToInput(kid.daily_send_limit_cents));
  const { run, busy, error } = useAction();
  const limitCents = limit === '' ? null : parseCents(limit);
  const limitChanged = limitCents !== (kid.daily_send_limit_cents ?? null);
  const locked = kid.pin_locked_until && new Date(kid.pin_locked_until) > new Date();

  return (
    <section className="flex flex-col gap-3">
      <h3 className="section-label">Controls</h3>
      <div className="rounded-field bg-surface-2 px-4 py-2">
        <Toggle label="Freeze wallet" checked={kid.frozen} disabled={busy}
          onChange={(frozen) => run(async () => { await rpc('set_frozen', { family_id: familyId, membership_id: kid.membership_id, frozen }); onChanged(); })} />
        <p className="pb-1 text-[13px] text-muted">A frozen wallet can still receive and save, but can&rsquo;t pay anyone.</p>
      </div>
      <form className="flex items-end gap-2" onSubmit={(e) => {
        e.preventDefault();
        run(async () => { await rpc('set_send_limit', { family_id: familyId, membership_id: kid.membership_id, limit_cents: limitCents }); onChanged(); });
      }}>
        <div className="flex-1">
          <AmountInput label="Daily send limit" value={limit} onChange={setLimit}
            hint={`Blank = no limit. Sent today: ${formatMoney(kid.sent_today_cents)}.`} />
        </div>
        <Button type="submit" variant="secondary" disabled={!limitChanged || (limit !== '' && limitCents == null)} className="mb-[26px]">Save</Button>
      </form>
      <div className="flex items-center gap-3 rounded-field bg-surface-2 px-4 py-3">
        <RotateCcw className="size-5 shrink-0" />
        <div className="flex-1">
          <p className="text-[15px] font-semibold">{!kid.has_pin ? 'No PIN set yet' : locked ? 'PIN locked (too many tries)' : 'PIN'}</p>
          <p className="text-[13px] text-muted">Resetting asks {kid.display_name} to choose a new one.</p>
        </div>
        <Button variant="ghost" className="h-9 px-3 text-[15px]" disabled={!kid.has_pin}
          onClick={() => confirm(`Reset ${kid.display_name}'s PIN?`) && run(async () => {
            await rpc('reset_member_pin', { family_id: familyId, membership_id: kid.membership_id });
            onChanged();
          })}>
          Reset
        </Button>
      </div>
      <ErrorText error={error} />
    </section>
  );
}

function LoginCode({ kid }) {
  const { familyId } = useFamily();
  const [code, setCode] = useState(null);
  const { run, busy, error } = useAction();
  const create = () => run(async () => setCode(await rpc('create_kid_login_code', { family_id: familyId, kid_id: kid.membership_id })));
  return (
    <div className="flex flex-col gap-5">
      {code && <QrPanel qrValue={`kinomy://kid-login?code=${code.code}`} link={`${location.origin}/app/kid-login?code=${code.code}`} expiresAt={code.expires_at} onExpire={create} />}
      <p className="text-center text-[15px] text-muted">
        {kid.display_name} scans this with the kinomy app (&ldquo;I&rsquo;m a kid&rdquo;), or opens the link on a computer. It works once, for 10 minutes. A new code replaces the old one.
      </p>
      <ErrorText error={error} />
      <Button onClick={create} busy={busy}>{code ? 'New code' : 'Create code'}</Button>
    </div>
  );
}

function SignOutEverywhere({ kid }) {
  const { familyId } = useFamily();
  const [msg, setMsg] = useState(null);
  const [busy, setBusy] = useState(false);
  async function go() {
    if (!confirm(`Sign ${kid.display_name} out on every device?`)) return;
    setBusy(true);
    try {
      const r = await api.signOutKidEverywhere(familyId, kid.membership_id);
      setMsg(`Signed out of ${r.revoked} ${r.revoked === 1 ? 'session' : 'sessions'}.`);
    } catch (err) {
      setMsg(errorMessage(err));
    } finally {
      setBusy(false);
    }
  }
  return <Row icon={LogOut} label="Sign out everywhere" hint={msg ?? 'Ends every session on every device'} onClick={go} busy={busy} />;
}

function Password({ kid, onDone }) {
  const { familyId } = useFamily();
  const [password, setPassword] = useState('');
  const { run, busy, error } = useAction();
  return (
    <form className="flex flex-col gap-5" onSubmit={(e) => {
      e.preventDefault();
      run(async () => { await api.resetKidPassword(familyId, kid.membership_id, password); onDone(); });
    }}>
      <p className="text-[15px] text-muted">For kids who sign in with a username and password. It also signs them out everywhere.</p>
      <TextInput label="New password" type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="new-password" minLength={8} maxLength={128} autoFocus />
      <ErrorText error={error} />
      <Button type="submit" busy={busy} disabled={password.length < 8}>Set password</Button>
    </form>
  );
}

function Remove({ kid, onDone }) {
  const { familyId, refresh } = useFamily();
  const askPin = usePin();
  const [key] = useState(newIdempotencyKey);
  const [typed, setTyped] = useState('');
  const { run, busy, error } = useAction();
  const go = () => run(async () => {
    const r = await askPin((pin) => api.removeKid(familyId, kid.membership_id, pin, key), { subtitle: `Remove ${kid.display_name}` });
    if (!r) return;
    refresh();
    onDone();
  });
  return (
    <div className="flex flex-col gap-5">
      <p className="text-[15px] text-muted">
        {formatMoney(kid.cash_cents + kid.savings_cents)} goes back to the family bank. Their name, handle, PIN and chore photos are deleted,
        and their login too if they aren&rsquo;t in another family. Past transactions stay, shown as &ldquo;Removed member&rdquo;. This can&rsquo;t be undone.
      </p>
      <TextInput label={`Type ${kid.handle} to confirm`} value={typed} onChange={(e) => setTyped(e.target.value)} autoCapitalize="none" spellCheck={false} />
      <ErrorText error={error} />
      <Button variant="danger" busy={busy} disabled={typed.trim().toLowerCase() !== kid.handle} onClick={go}>Remove {kid.display_name}</Button>
    </div>
  );
}
