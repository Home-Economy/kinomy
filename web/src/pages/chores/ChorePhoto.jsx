import { useEffect, useState } from 'react';
import { ImageOff } from 'lucide-react';
import { api } from '../../lib/api.js';
import { Spinner } from '../../components/ui.jsx';

/** Chore photos are private: fetched through the API with the session token. */
export default function ChorePhoto({ familyId, occurrenceId, className = '' }) {
  const [url, setUrl] = useState(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let objectUrl;
    let live = true;
    api.chorePhotoBlob(familyId, occurrenceId).then((blob) => {
      objectUrl = URL.createObjectURL(blob);
      if (live) setUrl(objectUrl);
    }, () => live && setFailed(true));
    return () => {
      live = false;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [familyId, occurrenceId]);

  return (
    <div className={`grid place-items-center overflow-hidden rounded-field bg-surface-2 ${className}`}>
      {url ? <img src={url} alt="Chore photo" className="size-full object-cover" />
        : failed ? <ImageOff className="size-6 text-muted" /> : <Spinner />}
    </div>
  );
}
