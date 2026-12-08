import { stickerFor } from './stickers.js';

/** A receipt or cart line's picture at row size: its sticker, else its emoji, else a dot. */
export default function LineArt({ icon, emoji, size = 20 }) {
  const sticker = stickerFor(icon);
  if (sticker) {
    return <img src={sticker.src} alt="" width={size} height={size} draggable={false} className="shrink-0 select-none object-contain" style={{ width: size, height: size }} />;
  }
  return <span aria-hidden className="leading-none" style={{ fontSize: size }}>{emoji ?? '•'}</span>;
}
