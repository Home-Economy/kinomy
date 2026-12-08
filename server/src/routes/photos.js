// Chore photos. Upload: the assigned kid sends an image, which is re-encoded
// to JPEG (stripping EXIF, including location) and stored privately; the app
// then passes the returned photo_path to submit_chore. View: anyone who can
// see the chore (row-level security decides) gets the image through the API.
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

export const photosRouter = Router();

photosRouter.post('/families/:familyId/chore-occurrences/:occurrenceId/photo', upload.single('photo'), async (req, res, next) => {
  try {
    const { familyId, occurrenceId } = req.params;
    if (!UUID.test(familyId) || !UUID.test(occurrenceId)) throw new HttpError(400, 'invalid_input');
    if (!req.file) throw new HttpError(400, 'photo_required');

    const { rows } = await asUser(req.userId, (c) => c.query(
      `SELECT 1 FROM chore_occurrences o JOIN memberships m ON m.id = o.assignee_id
       WHERE o.id = $1 AND o.family_id = $2 AND m.user_id = $3 AND m.status = 'active'
         AND o.status IN ('open', 'claimed', 'sent_back')`,
      [occurrenceId, familyId, req.userId]));
    if (!rows.length) throw new HttpError(403, 'not_your_chore');

    const type = await fileTypeFromBuffer(req.file.buffer);
    if (!type || !IMAGE_TYPES.has(type.mime)) throw new HttpError(415, 'unsupported_image');

    const jpeg = await sharp(req.file.buffer, { limitInputPixels: 50_000_000 })
      .rotate()
      .resize({ width: 1600, height: 1600, fit: 'inside', withoutEnlargement: true })
      .jpeg({ quality: 80, mozjpeg: true })
      .toBuffer();

    const photoPath = `chores/${familyId}/${occurrenceId}/${randomUUID()}.jpg`;
    await putFile(photoPath, jpeg);
    res.json({ ok: true, photo_path: photoPath });
  } catch (err) {
    next(err);
  }
});

photosRouter.get('/families/:familyId/chore-occurrences/:occurrenceId/photo', async (req, res, next) => {
  try {
    const { familyId, occurrenceId } = req.params;
    if (!UUID.test(familyId) || !UUID.test(occurrenceId)) throw new HttpError(400, 'invalid_input');
    // RLS: returns a row only if the caller can see this chore.
    const { rows } = await asUser(req.userId, (c) => c.query(
      'SELECT photo_path FROM chore_occurrences WHERE id = $1 AND family_id = $2', [occurrenceId, familyId]), { readOnly: true });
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
