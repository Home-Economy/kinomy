# Store Stickers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace native emoji as the default store item art with ~37 Bo-style stickers, stored in a new `icon` field, on web, iOS and Android.

**Architecture:** One catalog (`assets/stickers/catalog.json`) drives everything. A Codex-backed dev script generates the PNG masters, a sharp build script turns them into per-platform images plus generated catalog code, and a migration adds `icon` to items and sale lines. Each client renders photo → sticker → emoji → bag.

**Tech Stack:** Codex CLI 0.174 (image generation), Node 22 + sharp (from `server/package.json`), PostgreSQL plpgsql migrations, React 19 web, SwiftUI (xcodegen project), Jetpack Compose.

**Spec:** `docs/superpowers/specs/2026-12-07-store-stickers-design.md`

## Global Constraints

- No tests are written or run (user's global instruction). Verification is: migration applies, `npm run lint` and `npm run build` in `web/`, `xcodegen && xcodebuild` for iOS, `./gradlew assembleDebug` for Android.
- Commit after each task, semantic messages (`feat(store): …`, `chore(assets): …`).
- Sticker ids match `^[a-z0-9-]{1,32}$`. Android resource names replace `-` with `_`.
- Masters are 1254×1254 transparent PNG. Web 512px webp, apps 480px (iOS png imageset, Android webp), same encoder settings as `scripts/bo-assets.mjs`.
- Stickers never contain Bo. Bo's "one per screen" rule is unaffected.
- Saving a sticker also writes its fallback emoji to `emoji`, so older clients show an emoji.
- Photo beats icon beats emoji beats bag, everywhere.

## Review Focus

1. **Older client edits a stickered item** (sends `icon` null, same `emoji`, no photo): the icon is kept. If it changes the emoji, the icon is cleared. Owner: Task 4, verification step.
2. **Switching sticker → photo**: `icon` is stored null; switching photo → sticker clears `photo_path`. Owner: Task 4 (SQL) and Tasks 5–7 (editor sends exactly one of them).
3. **Unknown icon id** (catalog newer than the client): falls back to the emoji, never a blank tile or crash. Owner: Tasks 5–7, `stickerFor(id)` returns null.
4. **Past sales keep their art**: editing or archiving an item does not change the icon on existing sale lines (snapshot). Owner: Task 4 verification.
5. **Editor state crossover**: picking a sticker after typing a custom emoji replaces the emoji with the sticker's; typing a custom emoji deselects the sticker. Owner: Tasks 5–7.

---

### Task 1: Sticker catalog and the Codex generator script

**Files:**
- Create: `assets/stickers/catalog.json`
- Create: `scripts/gen-stickers.mjs`
- Create: `assets/stickers/ice-cream.png` (copy of the approved test, `/private/tmp/claude-501/s/216391836652/scratchpad/stickers/ice-cream.png`)

**Interfaces:**
- Produces: `catalog.json` = array of `{ "id": string, "label": string, "emoji": string, "group": string }` in display order. Groups in order: `Treats`, `Drinks`, `Food`, `Screen time`, `Fun and outings`, `Things`, `Privileges`. Entries exactly as the spec's table, labels in sentence case ("Ice cream", "Video game", "Stay up late").
- Produces: `node scripts/gen-stickers.mjs [--only id,id] [--jobs N]` writes missing masters to `assets/stickers/<id>.png` and always rewrites `assets/stickers/contact-sheet.png` (gitignored).

- [ ] **Step 1: Write `catalog.json`** with the 37 entries from the spec table.
- [ ] **Step 2: Implement `scripts/gen-stickers.mjs`.**
  For each catalog id with no master (or each `--only` id), up to `--jobs` (default 3) at a time:
  pipe the prompt on stdin to `codex exec --skip-git-repo-check -C <fresh temp dir> --image=assets/bo/saving.png --image=assets/stickers/ice-cream.png -`
  (the prompt must come via stdin: `--image` swallows a positional prompt). Snapshot the file list under `~/.codex/generated_images/` before and after; copy the one new PNG to `assets/stickers/<id>.png`. A run with no new PNG logs the id as failed and continues.
  Prompt template (exact):
  `Use your image generation tool. Attached are two reference images from our app: Bo the bull and an ice cream sticker. Generate ONE new sticker in exactly the same art style as both (thick dark-brown outline, soft cel shading, warm saturated colors, cute rounded shapes, no text, no characters, no animals, no faces) showing: {subject}. Centered, filling about 80% of the frame, fully transparent background, square. Do not write any files; just generate the image.`
  `{subject}` comes from a `SUBJECTS` map in the script, one short concrete description per id (e.g. `tv`: "a retro TV with a cheerful blue screen", `skip-chore`: "a golden ticket that says nothing, with a star stamp", `stay-up-late`: "a crescent moon with a small star and a night cap").
  Contact sheet: sharp composite, 6 columns, 200px cells on cream `#fff3d6`, label under each cell rendered via an SVG text overlay.
- [ ] **Step 3: Add `assets/stickers/contact-sheet.png` to `.gitignore`.**
- [ ] **Step 4: Verify** with `node scripts/gen-stickers.mjs --only candy,tv` — two new masters appear, contact sheet shows three cells.
- [ ] **Step 5: Commit** `feat(assets): add store sticker catalog and a Codex script that generates the art`.

### Task 2: Generate the full set and get it approved (human gate)

**Files:**
- Create: `assets/stickers/<id>.png` for every catalog id.

- [ ] **Step 1: Run** `node scripts/gen-stickers.mjs --jobs 3` until every id has a master.
- [ ] **Step 2: Review the contact sheet yourself** and regenerate (`rm` the master, `--only id`) any sticker that has a face/character, text, a background, a clipped edge, or a visibly different line weight.
- [ ] **Step 3: Show Jiayang the contact sheet** and wait for approval. Regenerate what they reject. Do not start Task 3 until they approve.
- [ ] **Step 4: Commit** `chore(assets): add the store sticker masters`.

### Task 3: Build script, generated catalogs, caching

**Files:**
- Create: `scripts/sticker-assets.mjs`
- Create (generated): `web/public/stickers/<id>.webp`, `web/src/pages/store/stickers.js`, `ios/Kinomy/Resources/Assets.xcassets/sticker-<id>.imageset/`, `ios/Kinomy/Features/Store/Stickers.swift`, `android/app/src/main/res/drawable-nodpi/sticker_<id>.webp`, `android/app/src/main/java/com/jiayangchen/kinomy/Stickers.kt`
- Modify: `server/src/web.js:62` (regex gains `stickers`)
- Modify: `docs/design-system.md` (new "Stickers" section after "Bo usage rules"; also update the `Mascot` pose list to all 12 poses)

**Interfaces:**
- Produces (web, `stickers.js`): `export const STICKERS` (catalog array), `export const STICKER_GROUPS` (group names in order), `export function stickerFor(id): {id,label,emoji,group,src} | null` where `src` is `/stickers/<id>.webp`.
- Produces (iOS, `Stickers.swift`): `struct Sticker: Identifiable { let id, label, emoji, group: String; var imageName: String { "sticker-\(id)" } }`, `enum Stickers { static let all: [Sticker]; static let groups: [String]; static func find(_ id: String?) -> Sticker? }`.
- Produces (Android, `Stickers.kt`): `data class Sticker(val id: String, val label: String, val emoji: String, val group: String, @DrawableRes val drawable: Int)`, `object Stickers { val all: List<Sticker>; val groups: List<String>; fun find(id: String?): Sticker? }` using direct `R.drawable.sticker_…` references (no `getIdentifier`).
- Every generated source file starts with `// Generated by scripts/sticker-assets.mjs from assets/stickers/catalog.json. Do not edit.`

- [ ] **Step 1: Implement `scripts/sticker-assets.mjs`** following `bo-assets.mjs` (same sharp loading, sizes, encoders, imageset `Contents.json`). It removes stale `web/public/stickers/`, `sticker-*.imageset` and `sticker_*.webp` before writing, and fails if a catalog id has no master.
- [ ] **Step 2: Run** `node scripts/sticker-assets.mjs`. Expected: `Built 37 stickers`.
- [ ] **Step 3: Update `server/src/web.js`** cache regex to `/[\\/](fonts|bo|stickers|og)[\\/]/` and write the design-system section (what stickers are, not Bo, how to add one: catalog entry → `gen-stickers` → `sticker-assets`).
- [ ] **Step 4: Commit** `feat(store): build store stickers for web, iOS and Android from one catalog`.

### Task 4: Database and API

**Files:**
- Create: `db/migrations/0038_store_item_icons.sql`
- Modify: `server/src/routes/rpc.js:57` (`save_store_item` list gains `'icon'` after `'emoji'`)

**Interfaces:**
- Produces: `store_items.icon`, `store_sale_lines.icon` (`text`, `CHECK (icon ~ '^[a-z0-9-]{1,32}$')`).
- Produces: `api.save_store_item(p_family_id uuid, p_item_id uuid, p_name text, p_emoji text, p_icon text, p_photo_path text, p_price_cents bigint, p_stock integer, p_kid_can_buy boolean, p_expected_stock integer DEFAULT NULL)`; the RPC body key is `icon`.
- Produces: every item JSON from `api.store` and every line JSON from `internal.sale_json` and `internal.register_lines` carry `icon` next to `emoji`.

- [ ] **Step 1: Write the migration.**
  - Add both columns with the check.
  - `DROP FUNCTION api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean, integer);` then recreate from `0018` with `p_icon`. Rules: `v_icon := nullif(btrim(p_icon), '')`; bad format → `internal.fail('invalid_input', 'icon')`; if `v_photo` is set, `v_icon := NULL`; on update, if `v_icon` and `v_photo` are null and `v_emoji IS NOT DISTINCT FROM` the row's current `emoji`, keep the row's current `icon`. Re-`GRANT EXECUTE … TO kinomy_user` with the new signature.
  - `CREATE OR REPLACE` `api.store` and `internal.sale_json` (from `0016`), `internal.register_lines` and `internal.new_register_sale` (from `0017`), and `api.buy_item` (from `0016`), each changed only to carry `icon` alongside `emoji` (JSON keys and `store_sale_lines` inserts).
  - Backfill: `UPDATE store_items SET icon = m.icon FROM (VALUES ('🍫','chocolate'),('🍬','candy'),('🍦','ice-cream'),('🍕','pizza'),('📺','tv'),('🎮','video-game'),('📱','phone'),('🛌','sleep-in'),('🍽️','pick-dinner'),('🚗','trip'),('🎬','movie'),('⭐','star')) m(emoji, icon) WHERE store_items.emoji = m.emoji AND photo_path IS NULL AND archived_at IS NULL;`
- [ ] **Step 2: Add `'icon'` to `save_store_item` in `rpc.js`.**
- [ ] **Step 3: Verify** `npm run db:up && npm run db:migrate` applies cleanly, then in `npm run db:psql` check Review Focus 1, 2 and 4 by hand against a seeded family: save with icon → old-style save (icon null, same emoji) keeps it → changed emoji clears it → photo clears it; a past sale line's icon is unchanged after editing the item.
- [ ] **Step 4: Commit** `feat(store): add an icon field to store items and sale lines`.

### Task 5: Web client

**Files:**
- Modify: `web/src/pages/store/ItemArt.jsx`, `ItemEditorModal.jsx`, `SaleModal.jsx:41`, `OrdersList.jsx:23-26`, `saleText.js:27`, `web/src/pages/register/RegisterPage.jsx:118`
- Create: `web/src/pages/store/LineArt.jsx`

**Interfaces:**
- Consumes: `stickerFor`, `STICKERS`, `STICKER_GROUPS` (Task 3); `icon` on items and lines (Task 4).
- Produces: `LineArt({ icon, emoji, size = 20 })` — sticker `<img>` at `size`px if `stickerFor(icon)`, else the emoji, else `•`. `saleArt(sale)` replaces `saleEmoji`, returning the first line with an icon or emoji as `{ icon, emoji }` or null.

- [ ] **Step 1: `ItemArt`**: insert the sticker branch after photo: `<img src={s.src} alt="" className="size-[72%] object-contain">`. Rename the `emojiClass` prop's users only if needed; keep it for the emoji branch.
- [ ] **Step 2: `LineArt` and `saleArt`**, and use them in `SaleModal`, `OrdersList` and `RegisterPage` cart lines.
- [ ] **Step 3: `ItemEditorModal`**: segmented `[['sticker','Sticker'],['photo','Photo']]`; default `'sticker'` unless the item has a photo. Grid of `STICKERS` under `STICKER_GROUPS` headings, 56px buttons, selected ringed `ring-2 ring-accent`. Below: `<input>` labelled "Something else? Use an emoji". Picking a sticker sets `icon` and `emoji = sticker.emoji`; typing sets `emoji` and `icon = null`. Save sends `icon` and `emoji` in sticker mode, `photo_path` with both null in photo mode. Remove the old `EMOJI` constant.
- [ ] **Step 4: Verify** `cd web && npm run lint && npm run build` pass.
- [ ] **Step 5: Commit** `feat(web): show Bo-style stickers for store items`.

### Task 6: iOS client

**Files:**
- Modify: `ios/Kinomy/Networking/Models.swift:199,230,255` (`icon: String?` on item and line; sale's first art), `ios/Kinomy/Features/Store/StoreShared.swift` (`ItemArt`, sale row at :115), `ItemEditorView.swift`, `ParentStoreView.swift:201`, `RegisterView.swift:78,99`

**Interfaces:**
- Consumes: `Stickers.find`, `Stickers.all`, `Stickers.groups`, `Sticker.imageName` (Task 3).
- Produces: `struct LineArt: View { let icon: String?; let emoji: String?; var size: CGFloat = 20 }` in `StoreShared.swift`, same fallback chain as web.

- [ ] **Step 1: Models**: decode `icon` (optional). `RegisterView.swift:78` passes `icon` through when it rebuilds a `StoreItem`.
- [ ] **Step 2: `ItemArt` sticker branch** (`Image(s.imageName).resizable().scaledToFit()` at 72% of the tile) and `LineArt` in the sale row, `ParentStoreView` line list and register cart.
- [ ] **Step 3: `ItemEditorView`**: same behaviour as Task 5 Step 3 (Sticker/Photo, grouped `LazyVGrid`, "Something else? Use an emoji" field, save payload).
- [ ] **Step 4: Verify** `cd ios && xcodegen && xcodebuild -scheme Kinomy -destination 'generic/platform=iOS Simulator' build` succeeds.
- [ ] **Step 5: Commit** `feat(ios): show Bo-style stickers for store items`.

### Task 7: Android client

**Files:**
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/Models.kt:140,166,191`, `StoreShared.kt` (`ItemArt` at :86, sale row at :158), `ItemEditor.kt`, `ParentStoreScreen.kt:260`, `RegisterScreen.kt:283`, `WalletScreen.kt:135`

**Interfaces:**
- Consumes: `Stickers.find`, `Stickers.all`, `Stickers.groups`, `Sticker.drawable` (Task 3).
- Produces: `@Composable fun LineArt(icon: String?, emoji: String?, size: Dp = 20.dp)` in `StoreShared.kt`.

- [ ] **Step 1: Models**: `val icon: String? = null` on item and line; the sale's first-art helper returns icon and emoji.
- [ ] **Step 2: `ItemArt` sticker branch** (`Image(painterResource(s.drawable), null, Modifier.fillMaxSize(.72f), contentScale = ContentScale.Fit)`) and `LineArt` in the sale row, parent line list, register cart and wallet sale row.
- [ ] **Step 3: `ItemEditor`**: same behaviour as Task 5 Step 3; remove `emojiSuggestions`.
- [ ] **Step 4: Verify** `cd android && ./gradlew assembleDebug` succeeds.
- [ ] **Step 5: Commit** `feat(android): show Bo-style stickers for store items`.
