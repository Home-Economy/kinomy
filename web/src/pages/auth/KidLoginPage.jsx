import { useState } from 'react';
import { Link, useSearchParams } from 'react-router';
import AuthLayout from './AuthLayout.jsx';
import { Button, ErrorText, TextInput } from '../../components/ui.jsx';
import { api } from '../../lib/api.js';
import { extractToken } from '../../lib/pendingInvite.js';
import { useAction } from '../../lib/useAction.js';
import { useTicketSignIn } from './useTicketSignIn.js';

/** A kid signs in with the one-time code a parent shows (Kids → name → Sign-in code). */
export default function KidLoginPage() {
  const [params] = useSearchParams();
  const [code, setCode] = useState(params.get('code') ?? '');
  const { run, busy, error } = useAction();
  const signInWithTicket = useTicketSignIn();

  function submit(e) {
    e.preventDefault();
    run(async () => {
      const { ticket } = await api.kidLogin(extractToken(code, 'code'));
      await signInWithTicket(ticket);
    });
  }

  return (
    <AuthLayout>
      <form onSubmit={submit} className="flex flex-col gap-5 rounded-card border border-line bg-surface p-6 sm:p-7">
        <div className="flex flex-col gap-1.5">
          <h1 className="display text-[28px]">Kid sign-in</h1>
          <p className="text-[14px] text-muted">
            Ask a parent to open <b className="font-semibold text-ink">Kids → your name → Sign-in code</b> and send you the link,
            or paste the code here. It works once, for 10 minutes.
          </p>
        </div>
        <TextInput label="Sign-in code" value={code} onChange={(e) => setCode(e.target.value)}
          autoComplete="one-time-code" spellCheck={false} placeholder="Paste the code or link" autoFocus />
        <ErrorText error={error} />
        <Button type="submit" busy={busy} disabled={code.trim().length < 16}>Sign in</Button>
        <p className="text-center text-[13px] text-muted">
          New to kinomy? Open your parent&rsquo;s invite link, or scan it with the phone app.{' '}
          <Link to="/" className="font-medium text-accent-text hover:underline">Back</Link>
        </p>
      </form>
    </AuthLayout>
  );
}
