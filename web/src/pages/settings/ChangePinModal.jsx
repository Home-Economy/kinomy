import { useState } from 'react';
import { ErrorText, Modal } from '../../components/ui.jsx';
import { PinPad } from '../../components/PinPad.jsx';
import { rpc } from '../../lib/api.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

const STEPS = { old: 'Current PIN', next: 'New PIN', confirm: 'New PIN again' };

/** Current PIN, then the new one twice. The server checks the current PIN. */
export default function ChangePinModal({ onClose }) {
  const { familyId } = useFamily();
  const [step, setStep] = useState('old');
  const [oldPin, setOldPin] = useState(null);
  const [next, setNext] = useState(null);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [shake, setShake] = useState(0);
  const [done, setDone] = useState(false);

  async function complete(pin) {
    setError(null);
    if (step === 'old') { setOldPin(pin); setStep('next'); return; }
    if (step === 'next') { setNext(pin); setStep('confirm'); return; }
    if (pin !== next) {
      setError("Those didn't match.");
      setShake((s) => s + 1);
      setStep('next');
      return;
    }
    setBusy(true);
    try {
      await rpc('change_pin', { family_id: familyId, old_pin: oldPin, new_pin: pin });
      setDone(true);
    } catch (err) {
      setError(err);
      setShake((s) => s + 1);
      setStep('old');
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title={done ? 'PIN changed' : STEPS[step]}>
      {done ? <p className="pb-4 text-[16px] text-muted">Use your new PIN from now on in this family.</p> : (
        <div className="flex flex-col items-center gap-6 pb-2">
          <PinPad onComplete={complete} busy={busy} shake={shake} resetKey={`${step}-${shake}`} />
          <ErrorText error={error} className="min-h-6" />
        </div>
      )}
    </Modal>
  );
}
