import { useEffect, useState } from 'react';
import { Button, ErrorText, Modal, Segmented, Spinner } from '../../components/ui.jsx';
import { QrPanel } from '../../components/QrPanel.jsx';
import { rpc } from '../../lib/api.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** One-time invite: kids 10 minutes (they set themselves up), parents 7 days. */
export default function InviteModal({ fixedKind, onClose }) {
  const { familyId } = useFamily();
  const [kind, setKind] = useState(fixedKind ?? 'kid');
  const [invite, setInvite] = useState(null);
  const [error, setError] = useState(null);
  const [n, setN] = useState(0);
  const request = `${familyId}:${kind}:${n}`;

  // Results are tagged with the request they answer, so a stale one never shows.
  useEffect(() => {
    let live = true;
    rpc('create_invite', { family_id: familyId, kind }).then(
      (r) => live && setInvite({ ...r, request }),
      (e) => live && setError({ err: e, request }));
    return () => { live = false; };
  }, [familyId, kind, request]);

  // Swap an expired code in place, unless the parent has moved on to another one.
  const refresh = () => rpc('create_invite', { family_id: familyId, kind }).then(
    (r) => setInvite((cur) => (cur?.request === request ? { ...r, request } : cur)));

  return (
    <Modal open onClose={onClose} title={kind === 'kid' ? 'Add a kid' : 'Invite a parent'}>
      <div className="flex flex-col gap-5">
        {!fixedKind && <Segmented label="Who" value={kind} onChange={setKind} options={[['kid', 'Kid'], ['parent', 'Parent']]} />}
        {invite?.request === request ? (
          <QrPanel qrValue={`kinomy://join?token=${invite.token}`} link={`${location.origin}/app/join?token=${invite.token}`} expiresAt={invite.expires_at} onExpire={refresh} />
        ) : error?.request === request ? <ErrorText error={error.err} /> : <div className="grid h-72 place-items-center"><Spinner /></div>}
        <p className="text-center text-[15px] text-muted">
          {kind === 'kid'
            ? "On your kid's phone: open kinomy, tap “I'm a kid: scan”, and scan this. Or send them the link. They pick their name, $handle and PIN. Works once."
            : 'Send this link to the other parent. It works once.'}
        </p>
        <Button variant="secondary" onClick={() => setN((x) => x + 1)}>New code</Button>
      </div>
    </Modal>
  );
}
