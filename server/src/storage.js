// Private file storage for chore photos. BunnyCDN Storage when configured,
// otherwise a local folder (development). Files are only ever served back
// through the API after a visibility check, never from a public URL.
import { mkdir, readFile, writeFile, unlink } from 'node:fs/promises';
import path from 'node:path';

const ZONE = process.env.BUNNY_STORAGE_ZONE;
const KEY = process.env.BUNNY_STORAGE_KEY;
const HOST = process.env.BUNNY_STORAGE_HOST || 'storage.bunnycdn.com';
const LOCAL_DIR = path.resolve(process.env.LOCAL_STORAGE_DIR || '.data/uploads');

// chores/<uuid>/<uuid>/<name>.jpg only: no traversal, no surprises.
const SAFE_PATH = /^chores\/[0-9a-f-]{36}\/[0-9a-f-]{36}\/[A-Za-z0-9._-]{1,100}$/;

function check(p) {
  if (!SAFE_PATH.test(p) || p.includes('..')) throw new Error(`unsafe storage path: ${p}`);
  return p;
}

const bunnyUrl = (p) => `https://${HOST}/${encodeURIComponent(ZONE)}/${p}`;

export const usingBunny = Boolean(ZONE && KEY);

export async function putFile(p, buffer, contentType) {
  check(p);
  if (usingBunny) {
    const res = await fetch(bunnyUrl(p), {
      method: 'PUT',
      headers: { AccessKey: KEY, 'Content-Type': contentType },
      body: buffer,
    });
    if (!res.ok) throw new Error(`bunny upload failed: ${res.status}`);
    return;
  }
  const file = path.join(LOCAL_DIR, p);
  await mkdir(path.dirname(file), { recursive: true });
  await writeFile(file, buffer);
}

export async function getFile(p) {
  check(p);
  if (usingBunny) {
    const res = await fetch(bunnyUrl(p), { headers: { AccessKey: KEY } });
    if (res.status === 404) return null;
    if (!res.ok) throw new Error(`bunny download failed: ${res.status}`);
    return Buffer.from(await res.arrayBuffer());
  }
  try {
    return await readFile(path.join(LOCAL_DIR, p));
  } catch (err) {
    if (err.code === 'ENOENT') return null;
    throw err;
  }
}

export async function deleteFile(p) {
  check(p);
  if (usingBunny) {
    const res = await fetch(bunnyUrl(p), { method: 'DELETE', headers: { AccessKey: KEY } });
    if (!res.ok && res.status !== 404) throw new Error(`bunny delete failed: ${res.status}`);
    return;
  }
  await unlink(path.join(LOCAL_DIR, p)).catch((err) => {
    if (err.code !== 'ENOENT') throw err;
  });
}
