import { useRef, useState } from 'react';
import { ImagePlus } from 'lucide-react';
import { AmountInput, Button, ErrorText, Field, Modal, Segmented, TextInput, Toggle } from '../../components/ui.jsx';
import { api, rpc } from '../../lib/api.js';
import { centsToInput, parseCents } from '../../lib/money.js';
import { useAction } from '../../lib/useAction.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import ItemArt from './ItemArt.jsx';
import { STICKER_GROUPS, STICKERS, stickerFor } from './stickers.js';

/** Add or edit a store item (parents). */
export default function ItemEditorModal({ item, onClose, onSaved }) {
  const { familyId } = useFamily();
  const [name, setName] = useState(item?.name ?? '');
  const [art, setArt] = useState(item?.photo_path ? 'photo' : 'sticker');
  const [icon, setIcon] = useState(item?.icon ?? null);
  const [emoji, setEmoji] = useState(item?.emoji ?? '');
  const [photoPath, setPhotoPath] = useState(item?.photo_path ?? null);
  const [preview, setPreview] = useState(null);
  const [price, setPrice] = useState(centsToInput(item?.price_cents));
  const [stock, setStock] = useState(item?.stock == null ? '' : String(item.stock));
  const [kidCanBuy, setKidCanBuy] = useState(item?.kid_can_buy ?? true);
  const { run, busy, error, setError } = useAction();
  const [uploading, setUploading] = useState(false);
  const file = useRef(null);
  const cents = parseCents(price);

  async function pickPhoto(e) {
    const f = e.target.files?.[0];
    e.target.value = '';
    if (!f) return;
    setUploading(true);
    setError(null);
    try {
      const r = await api.uploadItemPhoto(familyId, f);
      setPhotoPath(r.photo_path);
      setPreview(URL.createObjectURL(f));
    } catch (err) {
      setError(err);
    } finally {
      setUploading(false);
    }
  }

  const save = (e) => {
    e.preventDefault();
    run(async () => {
      await rpc('save_store_item', {
        family_id: familyId, item_id: item?.item_id ?? null, name,
        // A sticker saves its emoji too, so apps without stickers still show one.
        emoji: art === 'sticker' ? emoji : null, icon: art === 'sticker' ? icon : null,
        clear_icon: art === 'sticker' && icon === null,
        photo_path: art === 'photo' ? photoPath : null,
        price_cents: cents, stock: stock === '' ? null : Number(stock), kid_can_buy: kidCanBuy,
        // What the editor showed: stock only changes if the parent changed it.
        expected_stock: item ? item.stock : null,
      });
      onSaved();
    });
  };
  const archive = () => run(async () => {
    await rpc('archive_store_item', { family_id: familyId, item_id: item.item_id });
    onSaved();
  });

  return (
    <Modal open onClose={onClose} title={item ? 'Edit item' : 'New item'}>
      <form onSubmit={save} className="flex flex-col gap-5">
        <TextInput label="Name" value={name} maxLength={40} autoFocus={!item} placeholder="Candy bar"
          onChange={(e) => setName(e.target.value)} />
        <Segmented label="Picture" value={art} onChange={setArt} options={[['sticker', 'Sticker'], ['photo', 'Photo']]} />
        {art === 'sticker' ? (
          <div className="flex flex-col gap-4">
            {icon && !stickerFor(icon) && (
              <p role="status" className="text-sm text-muted">
                {emoji && <span aria-hidden>{emoji} </span>}Current sticker (from a newer version)
              </p>
            )}
            {STICKER_GROUPS.map((group) => (
              <div key={group}>
                <h3 className="mb-2 text-[13px] font-semibold text-muted">{group}</h3>
                <div className="flex flex-wrap gap-2">
                  {STICKERS.filter((st) => st.group === group).map((st) => (
                    <button key={st.id} type="button" title={st.label} aria-label={st.label} aria-pressed={icon === st.id}
                      onClick={() => { setIcon(st.id); setEmoji(st.emoji); }}
                      className={`grid size-14 place-items-center rounded-field bg-surface-2 transition hover:bg-surface-3 ${icon === st.id ? 'ring-2 ring-accent' : ''}`}>
                      <img src={st.src} alt="" loading="lazy" draggable={false} className="size-10 select-none object-contain" />
                    </button>
                  ))}
                </div>
              </div>
            ))}
            <Field label="Something else? Use an emoji">
              <input className="field" value={icon ? '' : emoji} maxLength={8} placeholder="😀"
                onChange={(e) => { setIcon(null); setEmoji(e.target.value); }} />
            </Field>
          </div>
        ) : (
          <button type="button" onClick={() => file.current?.click()} disabled={uploading}
            className="relative overflow-hidden rounded-tile bg-surface-2 transition hover:bg-surface-3">
            {preview ? <img src={preview} alt="" className="aspect-[4/3] w-full object-cover" />
              : photoPath && item ? <ItemArt familyId={familyId} item={item} className="aspect-[4/3] w-full" />
                : <span className="flex aspect-[4/3] w-full flex-col items-center justify-center gap-2 text-muted">
                  <ImagePlus className="size-8" /> {uploading ? 'Uploading…' : 'Add a photo'}
                </span>}
            <input ref={file} type="file" accept="image/jpeg,image/png,image/webp" hidden onChange={pickPhoto} />
          </button>
        )}
        <div className="grid grid-cols-2 gap-3">
          <AmountInput label="Price" value={price} onChange={setPrice} />
          <Field label="Stock" hint="Blank = unlimited">
            <input className="field tabular-nums" inputMode="numeric" value={stock} placeholder="∞"
              onChange={(e) => setStock(e.target.value.replace(/\D/g, '').slice(0, 5))} />
          </Field>
        </div>
        <Toggle label="Kids can buy from their phone" checked={kidCanBuy} onChange={setKidCanBuy} />
        <ErrorText error={error} />
        <Button type="submit" busy={busy || uploading}
          disabled={!name.trim() || !(cents > 0) || (art === 'photo' && !photoPath)}>
          {item ? 'Save' : 'Add to store'}
        </Button>
        {item && <Button variant="danger" busy={busy} onClick={archive}>Remove from store</Button>}
      </form>
    </Modal>
  );
}
