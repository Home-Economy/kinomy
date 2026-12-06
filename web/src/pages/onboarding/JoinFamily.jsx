import { useState } from 'react';
import OnboardingLayout from './OnboardingLayout.jsx';
import { Button, ErrorText, TextInput } from '../../components/ui.jsx';
import { HandleInput } from '../../components/HandleInput.jsx';
import { rpc } from '../../lib/api.js';
import { isValidHandle } from '../../lib/handle.js';
import { clearPendingInvite } from '../../lib/pendingInvite.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

const DEAD = ['invite_invalid', 'invite_used', 'invite_expired', 'already_member'];

/** Signed in, with an invite: pick your name and handle in that family. */
export default function JoinFamily({ token, onDone }) {
  const { didJoin } = useFamily();
  const [name, setName] = useState('');
  const [handle, setHandle] = useState('');
  const { run, busy, error } = useAction();

  function submit(e) {
    e.preventDefault();
    run(async () => {
      try {
        const r = await rpc('redeem_invite', { token, display_name: name.trim(), handle });
        clearPendingInvite();
        onDone();
        await didJoin(r.family_id);
      } catch (err) {
        if (DEAD.includes(err.code)) clearPendingInvite();
        throw err;
      }
    });
  }

  function skip() {
    clearPendingInvite();
    onDone();
  }

  return (
    <OnboardingLayout>
      <form onSubmit={submit} className="flex flex-col gap-5">
        <div className="flex flex-col gap-2">
          <h1 className="title text-[28px] lg:text-[32px]">Join a family</h1>
          <p className="text-[15px] text-muted">How should this family see you? Each family has its own name, handle, PIN and money.</p>
        </div>
        <TextInput label="Your name" value={name} onChange={(e) => setName(e.target.value)} maxLength={40} autoFocus autoComplete="given-name" />
        <HandleInput value={handle} onChange={setHandle} />
        <ErrorText error={error} />
        <Button type="submit" busy={busy} disabled={!name.trim() || !isValidHandle(handle)}>Join</Button>
        <Button variant="ghost" onClick={skip}>Not now</Button>
      </form>
    </OnboardingLayout>
  );
}
