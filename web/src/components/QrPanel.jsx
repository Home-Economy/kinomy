import { useEffect, useRef, useState } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import { Check, Copy } from 'lucide-react';

/**
 * A QR for the phone app to scan, a countdown, and a web link to copy.
 * With onExpire, an expired code is swapped for a fresh one: onExpire fetches
 * it and the parent passes the new expiresAt back in.
 */
export function QrPanel({ qrValue, link, expiresAt, onExpire }) {
  const [now, setNow] = useState(() => Date.now());
  const [copied, setCopied] = useState(false);
  const [triedFor, setTriedFor] = useState(null); // the expiresAt we already tried to replace
  const onExpireRef = useRef(onExpire);
  useEffect(() => { onExpireRef.current = onExpire; });
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);
  const left = Math.max(0, Math.round((new Date(expiresAt).getTime() - now) / 1000));
  const expired = left === 0;

  // Once per code: if the refresh fails, the code stays expired and says so.
  useEffect(() => {
    if (!expired || !onExpireRef.current) return;
    Promise.resolve(onExpireRef.current()).catch(() => {}).finally(() => setTriedFor(expiresAt));
  }, [expired, expiresAt]);
  const refreshing = expired && onExpire && triedFor !== expiresAt;
  const mm = Math.floor(left / 60);
  const ss = String(left % 60).padStart(2, '0');
  const long = left > 3600;

  async function copy() {
    await navigator.clipboard.writeText(link);
    setCopied(true);
    setTimeout(() => setCopied(false), 1500);
  }

  return (
    <div className="flex flex-col items-center gap-4">
      <div className={`rounded-tile bg-white p-4 transition ${left === 0 ? 'opacity-20 blur-sm' : ''}`}>
        <QRCodeSVG value={qrValue} size={220} level="M" />
      </div>
      <p className={`text-[15px] font-medium ${left || refreshing ? 'text-muted' : 'text-loss'}`}>
        {refreshing ? 'Getting a new code…' : left === 0 ? 'Expired' : long ? `Expires ${new Date(expiresAt).toLocaleDateString('en-US', { month: 'short', day: 'numeric' })}` : `Expires in ${mm}:${ss}`}
      </p>
      <button type="button" onClick={copy} className="flex w-full items-center gap-2 rounded-field bg-surface-2 px-4 py-3 text-left text-[14px] hover:bg-[#2c3449]">
        <span className="min-w-0 flex-1 truncate text-muted">{link}</span>
        {copied ? <Check className="size-4 text-gain" /> : <Copy className="size-4" />}
        <span className="sr-only">Copy link</span>
      </button>
    </div>
  );
}
