// Store item photos. Upload: a parent sends an image, which is re-encoded to
// JPEG (stripping EXIF, including location) and stored privately; the app then
// passes the returned photo_path to save_store_item. View: any member of the
// family (row-level security decides) gets the image through the API.
import { randomUUID } from 'node:crypto';
import { Router } from 'express';
import multer from 'multer';
import sharp from 'sharp';
import { fileTypeFromBuffer } from 'file-type';
import { asUser } from '../db.js';
import { HttpError } from '../errors.js';
import { getFile, putFile } from '../storage.js';

const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 10 * 1024 * 1024, files: 1 } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const IMAGE_TYPES = new Set(['image/jpeg', 'image/png', 'image/webp']);

export const storePhotosRouter = Router();

storePhotosRouter.post('/families/:familyId/store-items/photo', upload.single('photo'), async (req, res, next) => {
  try {
    const { familyId } = req.params;
    if (!UUID.test(familyId)) throw new HttpError(400, 'invalid_input');
    if (!req.file) throw new HttpError(400, 'photo_required');

    const { rows } = await asUser(req.userId, (c) => c.query('SELECT internal.is_parent($1) AS parent', [familyId]));
    if (!rows[0]?.parent) throw new HttpError(403, 'parent_only');

    const type = await fileTypeFromBuffer(req.file.buffer);
    if (!type || !IMAGE_TYPES.has(type.mime)) throw new HttpError(415, 'unsupported_image');

    const jpeg = await sharp(req.file.buffer, { limitInputPixels: 50_000_000 })
      .rotate()
      .resize({ width: 800, height: 800, fit: 'inside', withoutEnlargement: true })
      .jpeg({ quality: 80, mozjpeg: true })
      .toBuffer();

    const photoPath = `store/${familyId.toLowerCase()}/${randomUUID()}.jpg`;
    await putFile(photoPath, jpeg);
    res.json({ ok: true, photo_path: photoPath });
  } catch (err) {
    next(err);
  }
});

storePhotosRouter.get('/families/:familyId/store-items/:itemId/photo', async (req, res, next) => {
  try {
    const { familyId, itemId } = req.params;
    if (!UUID.test(familyId) || !UUID.test(itemId)) throw new HttpError(400, 'invalid_input');
    // RLS: returns a row only to members of the family.
    const { rows } = await asUser(req.userId, (c) => c.query(
      'SELECT photo_path FROM store_items WHERE id = $1 AND family_id = $2', [itemId, familyId]), { readOnly: true });
    if (!rows[0]?.photo_path) throw new HttpError(404, 'photo_not_found');
    const etag = `"${rows[0].photo_path}"`;
    if (req.get('if-none-match') === etag) {
      return res.set({ ETag: etag, 'Cache-Control': 'private, max-age=3600' }).status(304).end();
    }
    const file = await getFile(rows[0].photo_path);
    if (!file) throw new HttpError(404, 'photo_not_found');
    res.set({ 'Content-Type': 'image/jpeg', ETag: etag, 'Cache-Control': 'private, max-age=3600' }).send(file);
  } catch (err) {
    next(err);
  }
});
