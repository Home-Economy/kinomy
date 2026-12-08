import { useEffect, useState } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import { RefreshCw } from 'lucide-react';
import { Button, ErrorText, Modal } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import Receipt from './Receipt.jsx';

/**
 * The kid's QR pay code for the register: 60 seconds, works once. The kid
 * entered their PIN to get it. Switches to the receipt when the register uses it.
 */
export default function PayCodeModal({ code, onNewCode, onClose }) {
  const { familyId, home, versions } = useFamily();
  const [now, setNow] = useState(() => Date.now());
  const [sale, setSale] = useState(null);
  const [error, setError] = useState(null);
  const left = Math.max(0, Math.round((new Date(code.expires_at).getTime() - now) / 1000));

  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 250);
    return () => clearInterval(t);
  }, []);

  // Every realtime event for the family might be this code being used.
  useEffect(() => {
    let live = true;
    rpc('pay_code', { family_id: familyId, pay_code_id: code.pay_code_id }).then((r) => {
      if (live && r.status === 'used' && r.sale) setSale(r.sale);
    }, () => {});
    return () => { live = false; };
  }, [familyId, code.pay_code_id, versions.store]);

  return (
    <Modal open onClose={onClose} title={sale ? 'Paid' : 'Pay at the store'}>
      {sale ? (
        <Receipt sale={sale} title="You paid">
          <Button className="mt-3 w-full" onClick={onClose}>Done</Button>
        </Receipt>
      ) : (
        <div className="flex flex-col items-center gap-4">
          <p className="text-center text-[15px] text-muted">Show this to the parent at the register.</p>
          <div className={`relative rounded-tile bg-white p-5 transition ${left === 0 ? 'opacity-15 blur-sm' : ''}`}>
            <QRCodeSVG value={`kinomy://pay?code=${code.code}`} size={240} level="M" />
          </div>
          <p className="text-[20px] font-semibold">{home.me.display_name}</p>
          {left > 0 ? (
            <div className="flex w-full flex-col items-center gap-2">
              <div className="h-1.5 w-48 overflow-hidden rounded-full bg-surface-2">
                <div className="h-full rounded-full bg-accent transition-[width] duration-300" style={{ width: `${(left / 60) * 100}%` }} />
              </div>
              <p className="text-[14px] tabular-nums text-muted">Works once · {left}s left</p>
            </div>
          ) : (
            <>
              <p className="text-[15px] font-medium text-loss">This code expired.</p>
              <ErrorText error={error} />
              <Button className="w-full" onClick={() => onNewCode().catch(setError)}>
                <RefreshCw className="size-5" /> New code
              </Button>
            </>
          )}
        </div>
      )}
    </Modal>
  );
}
