// Private file storage for chore and store photos, on the server's disk
// (LOCAL_STORAGE_DIR; a Docker volume in production). Files are only ever
// served back through the API after a visibility check, never from a public URL.
import { mkdir, readFile, writeFile, unlink } from 'node:fs/promises';
import path from 'node:path';

const LOCAL_DIR = path.resolve(process.env.LOCAL_STORAGE_DIR || '.data/uploads');

// chores/<uuid>/<uuid>/<name>.jpg or store/<uuid>/<name>.jpg only: no traversal, no surprises.
const SAFE_PATH = /^(chores\/[0-9a-f-]{36}\/[0-9a-f-]{36}|store\/[0-9a-f-]{36})\/[A-Za-z0-9._-]{1,100}$/;

function check(p) {
  if (!SAFE_PATH.test(p) || p.includes('..')) throw new Error(`unsafe storage path: ${p}`);
  return p;
}

export async function putFile(p, buffer) {
  check(p);
  const file = path.join(LOCAL_DIR, p);
  await mkdir(path.dirname(file), { recursive: true });
  await writeFile(file, buffer);
}

export async function getFile(p) {
  check(p);
  try {
    return await readFile(path.join(LOCAL_DIR, p));
  } catch (err) {
    if (err.code === 'ENOENT') return null;
    throw err;
  }
}

export async function deleteFile(p) {
  check(p);
  await unlink(path.join(LOCAL_DIR, p)).catch((err) => {
    if (err.code !== 'ENOENT') throw err;
  });
}
