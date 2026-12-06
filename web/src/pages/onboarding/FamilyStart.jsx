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
        <h1 className="title text-[28px] lg:text-[32px]">Join with a code</h1>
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
          <h1 className="title text-[28px] lg:text-[32px]">Let&rsquo;s get you a family</h1>
          <p className="text-[15px] text-muted">Parents start a family. Everyone else joins one with an invite.</p>
        </div>
        <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          <Option icon={House} title="Start a family" body="You’ll be the family bank" onClick={() => setMode('create')} />
          <Option icon={Ticket} title="Join with a code" body="Use an invite from a parent" onClick={() => setMode('code')} />
        </ul>
        {onCancel && <Button variant="ghost" onClick={onCancel}>Cancel</Button>}
      </div>
    );
  }
  return <OnboardingLayout>{body}</OnboardingLayout>;
}

function Option({ icon: Icon, title, body, onClick }) {
  return (
    <li>
      <button type="button" onClick={onClick} className="flex w-full items-center gap-3.5 px-4 py-4 text-left transition-colors hover:bg-surface-2">
        <Icon className="size-5 shrink-0 text-accent-text" />
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="text-[16px] font-semibold">{title}</span>
          <span className="text-[13px] text-muted">{body}</span>
        </span>
        <ChevronRight className="size-4 text-muted" />
      </button>
    </li>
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
      <div className="flex flex-col gap-1.5"><h1 className="title text-[28px] lg:text-[32px]">Start a family</h1><p className="text-[15px] text-muted">You&rsquo;ll be its bank. You can invite another parent later.</p></div>
      <TextInput label="Family name" value={familyName} onChange={(e) => setFamilyName(e.target.value)} placeholder="Park" maxLength={60} autoFocus />
      <TextInput label="Your name" value={name} onChange={(e) => setName(e.target.value)} placeholder="Mom" maxLength={40} autoComplete="given-name" />
      <HandleInput value={handle} onChange={setHandle} />
      <ErrorText error={error} />
      <Button type="submit" size="lg" busy={busy} disabled={!familyName.trim() || !name.trim() || !isValidHandle(handle)}>Create family</Button>
      <Button variant="ghost" onClick={onBack}>Back</Button>
    </form>
  );
}
