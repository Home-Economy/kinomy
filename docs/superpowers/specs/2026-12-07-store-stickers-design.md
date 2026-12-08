# Store stickers: Bo-style item art

## Why

The store looks bad. Items show either a native emoji, which looks different on web, iOS and Android and
doesn't match kinomy, or a parent's phone photo, which is often badly lit and cluttered. What families
sell is generic (ice cream, screen time, drinks, outings), so a fixed set of illustrated stickers in Bo's
art style covers nearly every item and makes the store look like one designed thing.

## Goals

- A set of about 57 stickers in Bo's style (thick dark-brown outline, soft cel shading, warm colors,
  transparent background), without Bo himself in them.
- Stickers are the default way to picture a store item on all three clients.
- Existing items using one of the 12 preset emoji show the matching sticker with no action from parents.
- One source of truth for the sticker list, shared by web, iOS and Android.

## Non-goals

- Bo in the stickers. He keeps his "at most one per screen" rule; the stickers only share his style.
- Removing photos or custom emoji. Both stay, as the less prominent options.
- Making photos look better (auto-crop, background removal).
- Stickers anywhere outside the store (pay memos, chores).

## Anti-goals

- A sticker set that looks like a different artist drew each one. Consistency matters more than count.
- Breaking older app builds: an item saved with a sticker must still show something sensible on a client
  that doesn't know about stickers.

## Approaches

1. **Keep the `emoji` column as the key** and draw a sticker for known emoji on the client. No schema
   change, but stickers stay tied to what emoji exist.
2. **A new `icon` column** (`icon: "ice-cream"`). Cleaner data and independent of emoji; costs a migration,
   SQL function changes and work in all three clients.

**Picked: 2**, by Jiayang. To keep older builds working, saving a sticker also writes that sticker's emoji
into `emoji`, so a client that ignores `icon` still shows an emoji.

**Art:** generated with Codex CLI's image generation (decided by Jiayang), using a Bo master as the
style reference. A test (ice cream, `codex exec --image=assets/bo/saving.png`) matched the style and
came back as a 1254×1254 transparent PNG, the same format as the Bo masters.

## Design

### Sticker catalog (proposal)

`assets/stickers/catalog.json` is the one list: `{ id, label, emoji, group }` per sticker, in display order.

| Group | Stickers (id → fallback emoji). The second half of each row was added after the first set, on request for more popular rewards. |
|-------|--------------------------------|
| Treats | ice-cream 🍦, candy 🍬, chocolate 🍫, lollipop 🍭, cookie 🍪, donut 🍩, cake 🍰, popcorn 🍿, cupcake 🧁, chips 🥔 |
| Drinks | soda 🥤, boba 🧋, juice 🧃, hot-chocolate ☕, milkshake 🥛, slushie 🧊 |
| Food | pizza 🍕, burger 🍔, fries 🍟, taco 🌮, pancakes 🥞 |
| Screen time | tv 📺, video-game 🎮, tablet 📱, phone 📱, movie 🎬, extra-time ⏳, headphones 🎧, game-coins 🪙, gift-card 🎁 |
| Fun and outings | ticket 🎟️, trip 🚗, park 🛝, sleepover 🏕️, friend-over 🏠, arcade 🕹️, bowling 🎳, pool 🛟, mall 🛍️ |
| Things | toy 🧸, book 📚, gift 🎁, ball ⚽, art 🎨, star ⭐, blocks 🧱, trading-cards 🃏, slime 🫧, bike 🚲, nail-polish 💅 |
| Privileges | stay-up-late 🌙, sleep-in 🛌, skip-chore 🎫, pick-dinner 🍽️, front-seat 💺, pick-music 🎵, skip-veggies 🥦 |

### Art pipeline

- Masters: `assets/stickers/<id>.png`, 1254×1254 transparent PNG, committed like `assets/bo`.
- `scripts/gen-stickers.mjs` (a dev tool, run by hand): for each catalog id without a master, runs
  `codex exec` with a fixed prompt template, the Bo reference and the approved ice cream as a second
  reference, then copies the result out of `~/.codex/generated_images/` into `assets/stickers/`. Codex's own
  write into the repo failed in the test, so the script does the copy. It also writes a contact sheet
  (`sharp` composite grid) so all stickers can be reviewed side by side. Rejects are deleted and regenerated.
- `scripts/sticker-assets.mjs`, modelled on `scripts/bo-assets.mjs`: builds `web/public/stickers/<id>.webp`
  (512px), iOS image sets `sticker-<id>` (480px), Android `drawable-nodpi/sticker_<id_with_underscores>.webp`
  (480px), and generates the per-platform catalog code from `catalog.json`
  (`web/src/pages/store/stickers.js`, `ios/Kinomy/Features/Store/Stickers.swift`,
  `android/.../Stickers.kt`). Generated files are committed and marked as generated.
- `server/src/web.js` caches `/stickers/` like `/bo/` (a week, then revalidate).

### Data

New migration `0038_store_item_icons.sql`:

- `store_items.icon text`, `store_sale_lines.icon text`, both `CHECK (icon ~ '^[a-z0-9-]{1,32}$')`. The
  server checks the format only, not membership in the catalog, so adding stickers never needs a migration.
- `api.save_store_item` gains `p_icon` (added to `save_store_item` in `server/src/routes/rpc.js`).
  Precedence on save: photo, else icon, else emoji. When `p_icon` is null but `p_emoji` equals the item's
  current emoji and there is no photo, the existing icon is kept. This covers an older client editing an
  item's price without touching its picture: the RPC layer sends missing arguments as null.
- `icon` is added wherever `emoji` is returned or snapshotted: `api.store`, `internal.sale_json`,
  `internal.register_lines`, the `store_sale_lines` inserts in `buy_item` and the register path, and any
  later redefinition (the builder checks `0018`, `0026` and `0037` for the newest version of each).
- Backfill: set `icon` on live items whose emoji is one of the 12 presets
  (🍫 chocolate, 🍬 candy, 🍦 ice-cream, 🍕 pizza, 📺 tv, 🎮 video-game, 📱 phone, 🛌 sleep-in,
  🍽️ pick-dinner, 🚗 trip, 🎬 movie, ⭐ star). Past sale lines are left as they are.

### Clients (web, iOS, Android, the same behaviour)

- `ItemArt`: photo, else sticker for a known `icon`, else emoji, else the bag. Stickers render
  `object-contain` with some padding on the existing `surface-2` tile, not cropped to fill.
- Small rows that show a line's emoji today (register cart, sale detail, orders list, wallet sale row)
  show the sticker at row size when the line has a known icon.
- Item editor: the Picture control becomes **Sticker / Photo**. Sticker shows the catalog grid by group
  (tap to pick, selected one ringed in cobalt). Below the grid, a small "Something else? Use an emoji"
  field saves `emoji` with `icon` null. New items default to Sticker with nothing picked.
- Unknown icon ids (a newer catalog than the client has) fall back to the line's emoji.
- `docs/design-system.md` gains a short Stickers section: what they are, that they're not Bo, and that
  new stickers go through the catalog and both scripts.

## Left to the builder

- Exact prompt wording, and how many regenerations it takes to get a consistent set.
- Sticker padding and sizes in each tile and row.
- Model/decoder changes for `icon` in `Models.swift` and `Models.kt`.
- Whether the landing page's demo data uses stickers (fine either way).
