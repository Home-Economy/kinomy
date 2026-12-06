// askPin(action): shows the keypad, calls action(pin), and keeps the keypad
// open on a wrong PIN (the server counts attempts; 5 wrong locks it for 15
// minutes). Resolves with the action's result, or null if the user cancels.
import { createContext, useCallback, useContext, useRef, useState } from 'react';
import { Modal } from './ui.jsx';
import { PinPad } from './PinPad.jsx';
import { errorMessage } from '../lib/errors.js';

const PinContext = createContext(null);

export function PinProvider({ children }) {
  const [state, setState] = useState(null); // { title, subtitle }
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  const [shake, setShake] = useState(0);
  const [resetKey, setResetKey] = useState(0);
  const pending = useRef(null); // { action, resolve, reject }

  const askPin = useCallback((action, { title = 'Enter your PIN', subtitle } = {}) =>
    new Promise((resolve, reject) => {
      pending.current = { action, resolve, reject };
      setError(null);
      setResetKey((k) => k + 1);
      setState({ title, subtitle });
    }), []);

  function close(result = null) {
    pending.current?.resolve(result);
    pending.current = null;
    setState(null);
  }

  async function submit(pin) {
    const p = pending.current;
    if (!p) return;
    setBusy(true);
    setError(null);
    try {
      const result = await p.action(pin);
      pending.current = null;
      setState(null);
      p.resolve(result);
    } catch (err) {
      if (err?.code === 'wrong_pin') {
        setError(err);
        setShake((s) => s + 1);
        setResetKey((k) => k + 1);
      } else {
        // Not a PIN problem (insufficient funds, locked...): the caller shows it.
        pending.current = null;
        setState(null);
        p.reject(err);
      }
    } finally {
      setBusy(false);
    }
  }

  return (
    <PinContext.Provider value={askPin}>
      {children}
      <Modal open={!!state} onClose={() => close(null)} title={state?.title ?? ''}>
        <div className="flex flex-col items-center gap-6 pb-2">
          {state?.subtitle && (
            <p className="w-full rounded-md border border-line bg-bg px-4 py-3 text-center text-[15px] font-semibold">{state.subtitle}</p>
          )}
          <PinPad onComplete={submit} busy={busy} shake={shake} resetKey={resetKey} />
          <p role="alert" className="min-h-6 text-[14px] font-medium text-loss">{error ? errorMessage(error) : ''}</p>
        </div>
      </Modal>
    </PinContext.Provider>
  );
}

// eslint-disable-next-line react-refresh/only-export-components
export const usePin = () => useContext(PinContext);
