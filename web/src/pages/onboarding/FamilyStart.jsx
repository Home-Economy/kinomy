import { useState } from 'react';
import { ChevronRight, House, Ticket } from 'lucide-react';
import OnboardingLayout from './OnboardingLayout.jsx';
import JoinFamily from './JoinFamily.jsx';
import { Button, ErrorText, Mascot, TextInput } from '../../components/ui.jsx';
import { HandleInput } from '../../components/HandleInput.jsx';
import { rpc } from '../../lib/api.js';
import { isValidHandle } from '../../lib/handle.js';
import { extractToken } from '../../lib/pendingInvite.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** No family yet: a parent creates one, anyone can join with an invite. */
export default function FamilyStart({ onCancel }) {
  const [mode, setMode] = useState(null); // null | create | code
  const [code, setCode] = useState('');
  const [token, setToken] = useState(null);

  if (token) return <JoinFamily token={token} onDone={() => setToken(null)} />;

  let body;
  if (mode === 'create') body = <CreateFamily onBack={() => setMode(null)} />;
  else if (mode === 'code') {
    body = (
      <form className="flex flex-col gap-5" onSubmit={(e) => { e.preventDefault(); setToken(extractToken(code)); }}>
        <h1 className="display text-[32px]">Join with a code</h1>
        <p className="text-[15px] text-muted">Paste the invite link or code a parent sent you.</p>
        <TextInput label="Invite" value={code} onChange={(e) => setCode(e.target.value)} autoFocus spellCheck={false} placeholder="https://…/join?token=…" />
        <Button type="submit" disabled={extractToken(code).length < 16}>Continue</Button>
        <Button variant="ghost" onClick={() => setMode(null)}>Back</Button>
      </form>
    );
  } else {
    body = (
      <div className="flex flex-col gap-6">
        <div className="flex flex-col items-center gap-3 text-center">
          <Mascot pose="waving" size={130} />
          <h1 className="display text-[34px]">Let&rsquo;s get you a family</h1>
          <p className="text-[15px] text-muted">Parents start a family. Everyone else joins one with an invite.</p>
        </div>
        <Option icon={House} title="Start a family" body="You'll be the bank" onClick={() => setMode('create')} />
        <Option icon={Ticket} title="Join with a code" body="Use an invite from a parent" onClick={() => setMode('code')} />
        {onCancel && <Button variant="ghost" onClick={onCancel}>Cancel</Button>}
      </div>
    );
  }
  return <OnboardingLayout>{body}</OnboardingLayout>;
}

function Option({ icon: Icon, title, body, onClick }) {
  return (
    <button type="button" onClick={onClick}
      className="group flex items-center gap-3.5 rounded-tile border border-line bg-surface p-4 text-left transition hover:border-line-strong hover:bg-surface-2">
      <span className="grid size-10 shrink-0 place-items-center rounded-field border border-line bg-surface-2 text-muted group-hover:text-ink">
        <Icon className="size-[18px]" />
      </span>
      <span className="min-w-0 flex-1">
        <span className="block text-[16px] font-semibold text-ink">{title}</span>
        <span className="block text-[13px] text-muted">{body}</span>
      </span>
      <ChevronRight className="size-4 shrink-0 text-muted transition-transform group-hover:translate-x-0.5 group-hover:text-ink" />
    </button>
  );
}

function CreateFamily({ onBack }) {
  const { didJoin } = useFamily();
  const [familyName, setFamilyName] = useState('');
  const [name, setName] = useState('');
  const [handle, setHandle] = useState('');
  const { run, busy, error } = useAction();

  function submit(e) {
    e.preventDefault();
    run(async () => {
      const r = await rpc('create_family', {
        name: familyName.trim(), display_name: name.trim(), handle,
        timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      });
      await didJoin(r.family_id);
    });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5">
      <h1 className="display text-[32px]">Start a family</h1>
      <TextInput label="Family name" value={familyName} onChange={(e) => setFamilyName(e.target.value)} placeholder="The Chens" maxLength={60} autoFocus />
      <TextInput label="Your name" value={name} onChange={(e) => setName(e.target.value)} placeholder="Mom" maxLength={40} autoComplete="given-name" />
      <HandleInput value={handle} onChange={setHandle} />
      <ErrorText error={error} />
      <Button type="submit" busy={busy} disabled={!familyName.trim() || !name.trim() || !isValidHandle(handle)}>Create family</Button>
      <Button variant="ghost" onClick={onBack}>Back</Button>
    </form>
  );
}
