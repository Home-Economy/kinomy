import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';
import pg from 'pg';

test('store edits preserve a sticker until the editor explicitly replaces it with its matching emoji', async () => {
  const db = new pg.Client({
    connectionString: process.env.TEST_DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:54329/kinomy_test',
  });
  await db.connect();
  try {
    await db.query('BEGIN');
    await db.query('SET LOCAL ROLE kinomy_user');
    await db.query("SELECT set_config('request.jwt.claims', $1, true)", [JSON.stringify({ sub: `store_${randomUUID()}` })]);
    const [{ family }] = (await db.query("SELECT api.create_family('Store', 'Pat', 'pat', 'UTC') AS family")).rows;
    const familyId = family.family_id;

    for (const [icon, emoji] of [['tablet', '📱'], ['phone', '📱'], ['gift', '🎁'], ['gift-card', '🎁'], ['future-sticker', '🎁']]) {
      const [{ saved }] = (await db.query(
        "SELECT api.save_store_item($1, NULL, 'Reward', $2, NULL, 100, NULL, true, NULL, $3) AS saved",
        [familyId, emoji, icon],
      )).rows;
      const args = [familyId, saved.item_id, emoji];
      const readItem = async () => {
        const [{ store }] = (await db.query('SELECT api.store($1) AS store', [familyId])).rows;
        return store.items.find((item) => item.item_id === saved.item_id);
      };

      // Legacy clients omit the sticker and the clear flag when changing the price.
      await db.query("SELECT api.save_store_item($1, $2, 'Reward', $3, NULL, 200, NULL, true)", args);
      assert.equal((await readItem()).icon, icon);

      // An updated editor round-trips any sticker id, even one outside its catalog.
      await db.query(
        "SELECT api.save_store_item($1, $2, 'Reward', $3, NULL, 300, NULL, true, NULL, $4, false)", [...args, icon],
      );
      assert.equal((await readItem()).icon, icon);

      await db.query("SELECT api.save_store_item($1, $2, 'Reward', $3, NULL, 400, NULL, true, NULL, NULL, true)", args);
      const item = await readItem();
      assert.equal(item.icon, null);
      assert.equal(item.emoji, emoji);
      assert.equal(item.price_cents, 400);
    }
  } finally {
    await db.end();
  }
});
