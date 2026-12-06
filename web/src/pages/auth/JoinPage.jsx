import { useEffect, useState } from 'react';
import { Link, useSearchParams } from 'react-router';
import AuthLayout from './AuthLayout.jsx';
import { Button, ErrorText, Spinner, TextInput, buttonClass } from '../../components/ui.jsx';
import { HandleInput } from '../../components/HandleInput.jsx';
import { api } from '../../lib/api.js';
import { clearPendingInvite } from '../../lib/pendingInvite.js';
import { isValidHandle } from '../../lib/handle.js';
import { useAction } from '../../lib/useAction.js';
import { useTicketSignIn } from './useTicketSignIn.js';

/**
 * Signed out, opening an invite link. A kid invite lets the kid set up right
 * here (name and $handle; no email or password). A parent invite asks them to
 * make an account first; the invite is remembered and used after.
 */
export default function JoinPage() {
  const [params] = useSearchParams();
  const token = params.get('token') ?? '';
  const [preview, setPreview] = useState(null);
  const [loadError, setLoadError] = useState(null);
  const [name, setName] = useState('');
  const [handle, setHandle] = useState('');
  const { run, busy, error } = useAction();
  const signInWithTicket = useTicketSignIn();

  useEffect(() => {
    api.invitePreview(token).then(setPreview, (err) => {
      setLoadError(err);
      if (['invite_invalid', 'invite_used', 'invite_expired'].includes(err.code)) clearPendingInvite();
    });
  }, [token]);

  function submit(e) {
    e.preventDefault();
    run(async () => {
      const { ticket } = await api.kidSignup(token, name.trim(), handle);
      clearPendingInvite();
      await signInWithTicket(ticket);
    });
  }

  let body;
  if (loadError) {
    body = (
      <div className="flex flex-col gap-4">
        <h1 className="title text-[28px] lg:text-[32px]">Invite</h1>
        <ErrorText error={loadError} />
        <Link to="/" className="text-accent-text">Back to kinomy</Link>
      </div>
    );
  } else if (!preview) {
    body = <div className="grid place-items-center py-20"><Spinner /></div>;
  } else if (preview.kind === 'parent') {
    body = (
      <div className="flex flex-col gap-5">
        <h1 className="title text-[28px] lg:text-[32px]">Join {preview.family_name}</h1>
        <p className="text-[15px] text-muted">You&rsquo;ve been invited as a parent. Create an account or sign in, and you&rsquo;ll join right after.</p>
        <Link to="/sign-up" className={buttonClass('primary', 'lg')}>Create an account</Link>
        <Link to="/sign-in" className={buttonClass('secondary', 'lg')}>I have an account</Link>
      </div>
    );
  } else {
    body = (
      <form onSubmit={submit} className="flex flex-col gap-5">
        <div className="flex flex-col gap-2">
          <h1 className="title text-[28px] lg:text-[32px]">Join {preview.family_name}</h1>
          <p className="text-[15px] text-muted">Pick your name and handle. Next you&rsquo;ll choose a 4-digit PIN.</p>
        </div>
        <TextInput label="Your name" value={name} onChange={(e) => setName(e.target.value)} maxLength={40} autoFocus placeholder="Jake" />
        <HandleInput value={handle} onChange={setHandle} />
        <ErrorText error={error} />
        <Button type="submit" busy={busy} disabled={!name.trim() || !isValidHandle(handle)}>Join</Button>
        <p className="text-center text-[14px] text-muted">
          Already on kinomy? <Link to="/sign-in" className="text-accent-text">Sign in</Link> and you&rsquo;ll join with this invite.
        </p>
      </form>
    );
  }
  return <AuthLayout>{body}</AuthLayout>;
}
