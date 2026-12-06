import { useState } from 'react';
import OnboardingLayout from './OnboardingLayout.jsx';
import { ErrorText } from '../../components/ui.jsx';
import { PinPad } from '../../components/PinPad.jsx';
import { rpc } from '../../lib/api.js';
import { useFamily } from '../../state/FamilyProvider.jsx';

/** Every member sets a 4-digit PIN before using money in a family. */
export default function SetPin() {
  const { current, didSetPin } = useFamily();
  const [first, setFirst] = useState(null);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [shake, setShake] = useState(0);

  async function complete(pin) {
    if (!first) {
      setFirst(pin);
      setError(null);
      return;
    }
    if (pin !== first) {
      setFirst(null);
      setError("Those didn't match. Try again.");
      setShake((s) => s + 1);
      return;
    }
    setBusy(true);
    try {
      await rpc('set_pin', { family_id: current.family_id, pin });
      await didSetPin();
    } catch (err) {
      setFirst(null);
      setError(err);
      setBusy(false);
    }
  }

  return (
    <OnboardingLayout>
      <div className="flex flex-col items-center gap-6 text-center">
        <div className="flex flex-col gap-2">
          <h1 className="title text-[28px] lg:text-[32px]">{first ? 'Enter it again' : 'Choose a PIN'}</h1>
          <p className="text-[15px] text-muted">
            You&rsquo;ll use it to send money, accept requests and move savings in {current?.family_name}.
          </p>
        </div>
        <PinPad onComplete={complete} busy={busy} shake={shake} resetKey={`${first ? "again" : "first"}-${shake}`} />
        <ErrorText error={error} />
      </div>
    </OnboardingLayout>
  );
}
