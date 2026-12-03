import { useEffect, useRef, useState } from 'react';
import QrScannerLib from 'qr-scanner';
import { CameraOff } from 'lucide-react';

/** The camera, reading one QR code. Calls onCode once, then stops. */
export default function QrScanner({ onCode }) {
  const video = useRef(null);
  const done = useRef(false);
  const handler = useRef(onCode);
  const [failed, setFailed] = useState(false);

  useEffect(() => { handler.current = onCode; }, [onCode]);

  useEffect(() => {
    const scanner = new QrScannerLib(video.current, (result) => {
      if (done.current) return;
      done.current = true;
      scanner.stop();
      handler.current(result.data);
    }, { preferredCamera: 'environment', returnDetailedScanResult: true, highlightScanRegion: false, maxScansPerSecond: 10 });
    scanner.start().catch(() => setFailed(true));
    return () => scanner.destroy();
  }, []);

  return (
    <div className="relative aspect-square w-full overflow-hidden rounded-tile bg-black">
      <video ref={video} className="size-full object-cover" muted playsInline />
      {failed ? (
        <div className="absolute inset-0 flex flex-col items-center justify-center gap-2 p-6 text-center text-muted">
          <CameraOff className="size-8" />
          <p className="text-[15px]">Can&rsquo;t open the camera. Allow camera access, or send a request instead.</p>
        </div>
      ) : (
        <div aria-hidden className="pointer-events-none absolute inset-[18%] rounded-[24px] border-4 border-white/80 shadow-[0_0_0_999px_rgba(0,0,0,0.35)]" />
      )}
    </div>
  );
}
