import { useEffect, useState } from 'react';
import { ImageOff } from 'lucide-react';
import { api, getCachedPhotoUrl, loadCachedPhotoUrl } from '../../lib/api.js';
import { Spinner } from '../../components/ui.jsx';

/** Chore photos are private: fetched through the API with the session token and cached in memory. */
export default function ChorePhoto({ familyId, occurrenceId, className = '' }) {
  const cacheKey = `chore:${familyId}:${occurrenceId}`;
  const cached = getCachedPhotoUrl(cacheKey);
  const [loaded, setLoaded] = useState(() => (cached ? { key: cacheKey, url: cached } : null));
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    if (cached) return undefined;
    let live = true;
    loadCachedPhotoUrl(cacheKey, () => api.chorePhotoBlob(familyId, occurrenceId)).then((url) => {
      if (live) setLoaded({ key: cacheKey, url });
    }, () => live && setFailed(true));
    return () => { live = false; };
  }, [familyId, occurrenceId, cacheKey, cached]);

  const url = cached ?? (loaded?.key === cacheKey ? loaded.url : null);

  return (
    <div className={`grid place-items-center overflow-hidden rounded-field bg-surface-2 ${className}`}>
      {url ? <img src={url} alt="Chore photo" decoding="async" className="size-full object-cover" />
        : failed ? <ImageOff className="size-6 text-muted" /> : <Spinner />}
    </div>
  );
}
