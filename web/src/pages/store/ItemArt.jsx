import { useEffect, useState } from 'react';
import { ShoppingBag } from 'lucide-react';
import { api } from '../../lib/api.js';

/** An item's picture: its photo (private, fetched with the session token), else its emoji, else a bag. */
export default function ItemArt({ familyId, item, className = '', emojiClass = 'text-[44px]' }) {
  const [url, setUrl] = useState(null);
  const photo = item.photo_path;
  useEffect(() => {
    if (!photo) return undefined;
    let objectUrl;
    let live = true;
    api.itemPhotoBlob(familyId, item.item_id).then((blob) => {
      objectUrl = URL.createObjectURL(blob);
      if (live) setUrl(objectUrl);
    }, () => {});
    return () => {
      live = false;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [familyId, item.item_id, photo]);

  return (
    <div className={`grid place-items-center overflow-hidden bg-surface-2 ${className}`}>
      {photo && url ? <img src={url} alt="" className="size-full object-cover" />
        : item.emoji ? <span aria-hidden className={`leading-none ${emojiClass}`}>{item.emoji}</span>
          : <ShoppingBag aria-hidden className="size-1/3 text-muted" />}
    </div>
  );
}
