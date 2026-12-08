import { readFile } from 'node:fs/promises';

export async function readStickerCatalog() {
  const catalog = JSON.parse(await readFile(new URL('../assets/stickers/catalog.json', import.meta.url), 'utf8'));
  const ids = new Set();
  for (const { id } of catalog) {
    if (typeof id !== 'string' || !/^[a-z0-9-]{1,32}$/.test(id)) throw new Error(`Bad sticker id: ${id}`);
    if (ids.has(id)) throw new Error(`Duplicate sticker id: ${id}`);
    ids.add(id);
  }
  return catalog;
}
