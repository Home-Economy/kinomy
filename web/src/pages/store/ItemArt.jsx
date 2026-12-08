import { useEffect, useState } from 'react';
import { ShoppingBag } from 'lucide-react';
import { api, getCachedPhotoUrl, loadCachedPhotoUrl } from '../../lib/api.js';
import { stickerFor } from './stickers.js';

/** An item's picture: its photo (private, cached by immutable photo_path), else its sticker, else its emoji, else a bag. */
export default function ItemArt({ familyId, item, className = '', emojiClass = 'text-[44px]' }) {
  const photo = item.photo_path;
  const cacheKey = photo ? `item:${familyId}:${item.item_id}:${photo}` : null;
  const cached = cacheKey ? getCachedPhotoUrl(cacheKey) : null;
  const [loaded, setLoaded] = useState(() => (cached ? { key: cacheKey, url: cached } : null));

  useEffect(() => {
    if (!cacheKey || cached) return undefined;
    let live = true;
    loadCachedPhotoUrl(cacheKey, () => api.itemPhotoBlob(familyId, item.item_id)).then((url) => {
      if (live) setLoaded({ key: cacheKey, url });
    }, () => {});
    return () => { live = false; };
  }, [familyId, item.item_id, cacheKey, cached]);

  const url = cached ?? (loaded?.key === cacheKey ? loaded.url : null);
  const sticker = !photo ? stickerFor(item.icon) : null;

  return (
    <div className={`grid place-items-center overflow-hidden bg-surface-2 ${className}`}>
      {photo && url ? <img src={url} alt="" loading="lazy" decoding="async" className="size-full object-cover" />
        : sticker ? <img src={sticker.src} alt="" loading="lazy" decoding="async" draggable={false} className="size-[78%] select-none object-contain" />
          : item.emoji ? <span aria-hidden className={`leading-none ${emojiClass}`}>{item.emoji}</span>
            : <ShoppingBag aria-hidden className="size-1/3 text-muted" />}
    </div>
  );
}
