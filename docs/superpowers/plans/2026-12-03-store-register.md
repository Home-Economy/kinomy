# Store, Register, NFC Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A family store parents run: kids buy from their phone (charged now, handed over later), and parents sell at a register (iPhone or web) paid by NFC card, QR pay code or payment request, with refunds and a sales history.

**Architecture:** Same as Project 1. All money and stock rules live in new Postgres `api.*` SECURITY DEFINER functions (migrations 0014–0017) that post to the existing double-entry ledger. Express only whitelists the new RPCs and adds item-photo routes. The web app (`web/`) and iPhone app (`ios/`) are thin clients; realtime comes from a `pg_notify` trigger on sales.

**Tech Stack:** Postgres 17 (plpgsql, pgcrypto, pg_cron), Express 4, React 19 + React Router 7 + Tailwind 4 + lucide-react + axios, `qr-scanner` (web camera QR), SwiftUI + Core NFC + AVFoundation (iOS).

**Spec:** `docs/superpowers/specs/2026-12-03-store-register-design.md`

## Global Constraints

- **Owner rule: do not write or run tests** (unit, integration, pgTAP, browser) unless the owner asks. This overrides the TDD steps of the writing-plans template. Verification is: migrations apply cleanly (`npm run db:migrate`), a short manual `psql` smoke where a task says so, `npm run lint` and `npm run build` in `web/`, `node --check` for server files. iOS cannot be built on this Linux machine; write it carefully and say so.
- Money moves only inside `api.*` functions. Integer cents (`bigint`) everywhere. No floats.
- Every charging function takes `idempotency_key` and follows the `0004_payments.sql` order: who → validate → PIN (wrong PIN *returned* via `internal.verify_pin`, not raised) → `internal.idem_begin` → lock, check, post, notify → `internal.idem_finish`.
- Item price > 0 and ≤ 100000 cents ($1,000). Name ≤ 40 chars. Quantity 1–10 on the phone. Pay codes: ≥128-bit random, base64url, stored hashed, 60 s, single use, new one voids old. Store requests expire after 5 minutes. Card per-tap cap required, default 500 cents.
- Store spending: kid Cash → treasury, txn kind `store_purchase`; refund treasury → kid Cash, kind `store_refund`. Frozen wallet can't buy (any method). Not counted in the daily send limit. Parents can't buy.
- API changes are **additive only** (new functions, new keys). Never change existing `home` keys such as `requests_incoming`; the Android app in progress must keep working.
- Tablets use the web register; iOS stays iPhone-only (`TARGETED_DEVICE_FAMILY: "1"`). NFC on the register only on iPhone, and only when the family has ≥1 active card.
- Cobalt look (tokens in `web/src/index.css` / `ios/Kinomy/Theme/Theme.swift`), pill buttons, 28px cards, Bricolage for totals.
- Semantic commits (`feat(db): …`, `feat(server): …`, `feat(web): …`, `feat(ios): …`, `docs: …`), one per task at least.

## Review Focus

1. **Two charges racing for the last item in stock** (a phone buy and a register sale at once): exactly one succeeds, the other gets `out_of_stock`; stock never goes negative. → Task 3 locks item rows `FOR UPDATE` in id order before posting.
2. **The same pay code scanned twice** (double camera read, or two registers): one sale only; the second scan with a *different* idempotency key gets `code_used`. → Task 4 marks the code used in the same transaction, `UPDATE … WHERE used_at IS NULL RETURNING`.
3. **The kid approves a store request after it expired or was canceled**: no charge, `request_expired` / `request_closed`. → Task 4 `respond_store_request` checks status and `expires_at` under `FOR UPDATE`.
4. **Refund of a sale whose item was since archived or re-stocked by hand**: refund still succeeds; stock is incremented only for lines whose item still has non-null stock. → Task 3 `refund_sale`.
5. **Parent edits price while the kid's buy sheet is open / the register cart is stale**: `price_changed`, nothing charged, client reloads. → Task 3 `buy_item` (`expected_price_cents`) and Task 4 cart helper (`amount_cents` must equal the recomputed total).

Manual smoke for 1–3 is in Task 4 Step 4.

---

## File Structure

| File | Responsibility |
|---|---|
| `db/migrations/0014_store_kinds.sql` | `ALTER TYPE txn_kind ADD VALUE` ×2 (own file: new enum values can't be used in the transaction that adds them) |
| `db/migrations/0015_store_tables.sql` | Tables, enums, RLS, grants, realtime trigger |
| `db/migrations/0016_store_shop.sql` | Items, shop reads, phone purchase, hand-over, refund, sales history, shared sale helpers |
| `db/migrations/0017_store_register.sql` | Pay codes, cards, register charges, store requests, `verify_pin`, expiry job, `home` additions |
| `server/src/routes/rpc.js` | Whitelist + allow arrays of strings |
| `server/src/routes/storePhotos.js` | Item photo upload/view |
| `server/src/app.js` | Mount `storePhotosRouter` |
| `web/src/lib/api.js` | `uploadItemPhoto`, `itemPhotoBlob` |
| `web/src/pages/store/*` | Kid shop, orders, pay code, parent store, items, sales, cards |
| `web/src/pages/register/*` | Register (full-screen, outside `Shell`) |
| `web/src/pages/home/RequestsSection.jsx` | Store requests for kids |
| `ios/Kinomy/Networking/{Models,APIClient}.swift` | Store models and calls |
| `ios/Kinomy/Features/Store/*` | Kid shop, pay code, parent store, register, NFC |
| `ios/Kinomy/Security/NFCReader.swift` | Core NFC wrapper |
| `docs/decisions.md`, `README.md`, `docs/android-handoff.md` | Docs |

---

### Task 1: Store schema (0014, 0015)

**Files:**
- Create: `db/migrations/0014_store_kinds.sql`, `db/migrations/0015_store_tables.sql`

**Interfaces:**
- Produces: enum values `store_purchase`, `store_refund`; enums `store_sale_status` (`awaiting_payment, to_hand_over, handed_over, refunded, declined, canceled, expired`), `store_channel` (`shop, register`), `store_method` (`phone, nfc, qr, request`); tables below; trigger event `{type:'store_sale', id, family_id, membership_ids:[kid_id]}`.

- [ ] **Step 1: Write `0014_store_kinds.sql`**: `ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'store_purchase'; … 'store_refund';` and nothing else.

- [ ] **Step 2: Write `0015_store_tables.sql`** with:
  - `store_method` enum: `phone, nfc, qr, request` (keypad vs items is a property of the lines, not the method).
  - `store_items(id uuid pk, family_id fk, name text 1–40, emoji text ≤ 16 null, photo_path text null, price_cents bigint CHECK (price_cents BETWEEN 1 AND 100000), stock integer null CHECK (stock >= 0), kid_can_buy boolean default true, sort_order integer not null default 0, archived_at timestamptz, created_by fk memberships, created_at)`. Index `(family_id, sort_order) WHERE archived_at IS NULL`.
  - `store_sales(id uuid pk, seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE, family_id, kid_id fk memberships, channel, method store_method null, status, total_cents bigint > 0, note text ≤ 140, transaction_id fk transactions null, refund_transaction_id fk null, card_id fk store_cards null, created_by fk memberships, created_at, paid_at, handed_over_at, refunded_at, resolved_at, expires_at)`. Indexes `(family_id, seq DESC)`, `(family_id, status)`, `(kid_id, status)`.
  - `store_sale_lines(id bigint identity pk, sale_id fk ON DELETE CASCADE, item_id fk null, name text, emoji text, unit_price_cents bigint > 0, quantity integer 1–99)`.
  - `store_cards(id, family_id, kid_id, uid_hash text, uid_last4 text, per_tap_cap_cents bigint not null default 500 CHECK (> 0 AND <= 100000), frozen boolean default false, removed_at, created_by, created_at)`; `UNIQUE (family_id, uid_hash) WHERE removed_at IS NULL`.
  - `pay_codes(id, family_id, kid_id, code_hash text unique, expires_at, used_at, voided_at, sale_id fk null, created_at)`.
  - RLS enabled on all five; `kinomy_user` SELECT only. Policies: items visible to members of the family (`family_id IN (SELECT internal.my_family_ids())`); sales and lines visible to parents of the family or the kid (`kid_id IN (SELECT internal.my_membership_ids())`); cards and pay codes: parents only for cards, nobody for `pay_codes` (no policy).
  - Trigger `store_sales_notify AFTER INSERT OR UPDATE OF status` → `pg_notify('kinomy_events', json_build_object('type','store_sale','id',NEW.id,'family_id',NEW.family_id,'membership_ids',json_build_array(NEW.kid_id))::text)`. `server/src/realtime.js` `wants()` already routes `membership_ids` events to those members and the family's parents.

- [ ] **Step 3: Apply.** Run `npm run db:migrate`. Expected: `applied 0014_store_kinds.sql`, `applied 0015_store_tables.sql`.

- [ ] **Step 4: Commit** `feat(db): add store tables and transaction kinds`

---

### Task 2: Items and shop reads (0016, part 1)

**Files:**
- Create: `db/migrations/0016_store_shop.sql` (this task writes the first half; Task 3 appends before applying)

**Interfaces:**
- Consumes: Task 1 tables; `internal.require_parent`, `internal.require_member`, `internal.clean_name`, `internal.member_card`, `internal.fail`.
- Produces:
  - `api.save_store_item(p_family_id uuid, p_item_id uuid, p_name text, p_emoji text, p_photo_path text, p_price_cents bigint, p_stock integer, p_kid_can_buy boolean) → {ok, item_id}` (null `p_item_id` creates, appended at max `sort_order`+1; `p_stock` null = unlimited; `p_photo_path` must start with `store/<family_id>/` or be null, else `invalid_input`).
  - `api.reorder_store_items(p_family_id uuid, p_item_ids uuid[]) → {ok}` (sets `sort_order` to array position; ids not in the family → `item_not_found`).
  - `api.archive_store_item(p_family_id uuid, p_item_id uuid) → {ok}`.
  - `internal.sale_json(p_sale_id uuid) → jsonb`: `{sale_id, seq, kid: member_card, channel, method, status, total_cents, note, lines:[{item_id,name,emoji,unit_price_cents,quantity}], created_at, paid_at, handed_over_at, refunded_at, expires_at, card_last4}`.
  - `api.store(p_family_id uuid) → {ok, items:[{item_id,name,emoji,photo_path,price_cents,stock,kid_can_buy,sort_order}], has_cards bool, to_hand_over:[sale_json] (parents; oldest first; [] for kids), my_orders:[sale_json] (kids; last 20 paid sales, newest first; [] for parents)}`. Kids see only `kid_can_buy` active items; parents see all active items.
  - `api.store_sale(p_family_id uuid, p_sale_id uuid) → {ok, sale: sale_json}` (parent of the family or the sale's kid, else `sale_not_found`).

- [ ] **Step 1: Write the functions above** in `0016_store_shop.sql`, each `LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public` with `GRANT EXECUTE … TO kinomy_user`, matching the house style of `0005_chores.sql`. Error codes: `item_not_found`, `invalid_input`, `not_parent` (from `require_parent`).

- [ ] **Step 2: Commit nothing yet** — Task 3 finishes the file, then it's applied once.

---

### Task 3: Phone purchase, hand-over, refund, sales history (0016, part 2)

**Files:**
- Modify: `db/migrations/0016_store_shop.sql` (append)

**Interfaces:**
- Consumes: Task 2; `internal.verify_pin`, `internal.idem_begin/idem_finish`, `internal.fingerprint`, `internal.post_transaction(family, kind, initiated_by, memo, account_ids[], amounts[])`, `internal.account_id`, `internal.treasury_id`, `internal.lock_accounts` (the id-ordered lock helper in `0002_ledger.sql`), `internal.notify`, `internal.notify_parents`, `internal.fmt_cents`.
- Produces:
  - `internal.take_stock(p_lines jsonb) → void`: locks the referenced `store_items` rows `FOR UPDATE` **in item id order**, fails `out_of_stock` (detail: `"<name>: <n> left"`) if any stocked item has less than the summed quantity or is archived (`item_not_found`), then decrements.
  - `internal.complete_sale(p_sale_id uuid, p_method store_method, p_status store_sale_status) → uuid` (transaction id): checks kid not frozen (`wallet_frozen`), calls `take_stock`, posts `store_purchase` kid Cash −total / treasury +total with memo = `internal.sale_memo(lines)` (`"Candy bar ×2, Screen time"`, truncated to 140; keypad line uses the note or `"Store"`), `metadata = {sale_id}`; sets `transaction_id, method, status, paid_at` (and `handed_over_at` when status = `handed_over`). `insufficient_funds` is raised by `internal.post_transaction` itself (`0002_ledger.sql`), so nothing extra is needed.
  - `api.buy_item(p_family_id uuid, p_item_id uuid, p_quantity integer, p_expected_price_cents bigint, p_pin text, p_idempotency_key text) → {ok, sale: sale_json}`. Caller must be a kid (`not_kid`); item active and `kid_can_buy` (`item_not_found`); quantity 1–10 (`invalid_input`); price ≠ expected → `price_changed`. Creates sale (`channel shop`, `created_by` kid), one line, then `complete_sale(…, 'phone', 'to_hand_over')`. Notifies parents `store_order` "New store order" / `"<kid> bought <memo> — hand it over"`, kid `store_receipt`.
  - `api.mark_handed_over(p_family_id uuid, p_sale_id uuid) → {ok, sale}`: parent; status must be `to_hand_over` (else `sale_not_pending`); no PIN.
  - `api.refund_sale(p_family_id uuid, p_sale_id uuid, p_pin text, p_idempotency_key text) → {ok, sale}`: parent + PIN; status `to_hand_over` or `handed_over` (else `already_refunded` if `refunded`, `sale_not_paid` otherwise); posts `store_refund` treasury −total / kid Cash +total (works when frozen); restocks lines whose item still exists with non-null stock; notifies kid `store_refund` "Refund" / `"<parent> refunded <amount> for <memo>"`.
  - `api.sales(p_family_id uuid, p_kid_id uuid, p_before_seq bigint, p_limit integer) → {ok, items:[sale_json], today_cents}`: parent; paid statuses only (`to_hand_over, handed_over, refunded`), newest first by `seq`, limit default 30 max 100; `today_cents` = sum of non-refunded totals paid since `internal.family_day_start`.

- [ ] **Step 1: Append the functions** above.

- [ ] **Step 2: Apply.** `npm run db:migrate` → `applied 0016_store_shop.sql`.

- [ ] **Step 3: Smoke in `npm run db:psql`** as in `db/tests/05_payments.sql`'s setup (set `request.jwt.claims` and `SET ROLE kinomy_user`): parent creates an item with stock 1, kid with $5 buys it → `ok`, stock 0; second buy → `out_of_stock`; parent refunds → kid cash back to $5, stock 1; refund again → `already_refunded`. Wrap in `BEGIN … ROLLBACK`.

- [ ] **Step 4: Commit** `feat(db): store items, phone purchases, hand-over and refunds`

---

### Task 4: Register, pay codes, cards, store requests (0017)

**Files:**
- Create: `db/migrations/0017_store_register.sql`

**Interfaces:**
- Consumes: Tasks 2–3 (`complete_sale`, `sale_json`).
- Produces:
  - `internal.register_lines(p_family_id uuid, p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint, p_note text) → jsonb` (`{lines, total_cents}`): with items, arrays same length 1–50, quantities 1–99, any active item (phone switch ignored), total must equal `p_amount_cents` else `price_changed`; with no items, a single keypad line (`item_id null`, name = cleaned note or `'Store'`, unit = `require_amount(p_amount_cents)`).
  - `internal.new_register_sale(p_parent memberships, p_kid memberships, p_lines jsonb, p_note text, p_status store_sale_status, p_expires_at timestamptz) → uuid`.
  - `api.create_pay_code(p_family_id uuid, p_pin text) → {ok, pay_code_id, code, expires_at}`: kid + PIN; frozen → `wallet_frozen`; voids the kid's other unused codes; code = base64url of `gen_random_bytes(18)` (24 chars), stored as `encode(digest(code,'sha256'),'hex')`; `expires_at = now() + 60s`.
  - `api.pay_code(p_family_id uuid, p_pay_code_id uuid) → {ok, status: 'active'|'used'|'expired'|'voided', sale: sale_json|null}`: the code's kid only.
  - `api.register_charge_code(p_family_id uuid, p_code text, p_item_ids uuid[], p_quantities integer[], p_amount_cents bigint, p_note text, p_idempotency_key text) → {ok, sale}`: parent; strip a `kinomy://pay?code=` prefix; `UPDATE pay_codes SET used_at = now() WHERE code_hash = … AND family_id = … AND used_at IS NULL AND voided_at IS NULL AND expires_at > now() RETURNING` — no row → `code_invalid` (unknown/expired/voided) or `code_used`; then sale (`register`, `handed_over`) + `complete_sale(…, 'qr', 'handed_over')`; sets `pay_codes.sale_id`; kid notified `store_receipt`.
  - `api.register_charge_card(p_family_id uuid, p_card_uid text, … same cart args …, p_idempotency_key text) → {ok, sale}`: parent; UID normalized (hex, upper, no separators, 8–20 hex chars else `invalid_input`); hash = `encode(digest(p_family_id::text || ':' || uid, 'sha256'), 'hex')`; unknown/removed → `card_not_found`; frozen → `card_frozen`; total > cap → `over_card_limit` (detail: cap as money); method `nfc`, `card_id` set.
  - `api.add_store_card(p_family_id uuid, p_kid_id uuid, p_card_uid text, p_per_tap_cap_cents bigint) → {ok, card_id}` (cap null → 500; already registered in this family → `card_in_use`), `api.update_store_card(p_family_id uuid, p_card_id uuid, p_per_tap_cap_cents bigint, p_frozen boolean) → {ok}` (null = unchanged), `api.remove_store_card(p_family_id uuid, p_card_id uuid) → {ok}`; `api.store` gains `cards:[{card_id, kid: member_card, uid_last4, per_tap_cap_cents, frozen}]` for parents (redefine `api.store` here with `CREATE OR REPLACE`).
  - `api.register_request(p_family_id uuid, p_kid_id uuid, … cart args …, p_idempotency_key text) → {ok, sale}`: parent; kid must be a kid of the family; frozen → `wallet_frozen`; sale status `awaiting_payment`, `expires_at = now() + 5 min`, no stock taken; kid notified `store_request` "Pay at the store?" / `"<parent> asks you to pay <amount> for <memo>"` with `{sale_id}`.
  - `api.respond_store_request(p_family_id uuid, p_sale_id uuid, p_accept boolean, p_pin text, p_idempotency_key text) → {ok, sale}`: the sale's kid; `FOR UPDATE`; not `awaiting_payment` → `request_closed`; `expires_at <= now()` → set `expired`, return `request_expired`; decline needs no PIN → `declined`; accept needs PIN → `complete_sale(…, 'request', 'handed_over')`.
  - `api.cancel_store_request(p_family_id uuid, p_sale_id uuid) → {ok}`: parent; only from `awaiting_payment` → `canceled`.
  - `api.verify_pin(p_family_id uuid, p_pin text) → {ok:true}` or the `verify_pin` error object (for leaving the register).
  - `internal.expire_store_requests(p_now timestamptz) → integer`; redefine `internal.run_jobs` (copy of the 0007 body) adding `'store_requests_expired', internal.expire_store_requests(p_now)` and `DELETE FROM pay_codes WHERE expires_at < p_now - interval '1 day'`.
  - Redefine `api.home` (copy of 0009 body) adding keys only: `to_hand_over_count` (parents, else null) and `store_requests` (kids: `[sale_json]` of `awaiting_payment` not expired, newest first; parents `[]`).

- [ ] **Step 1: Write the functions above**, all fingerprints including method name, family, kid/code-hash/card-hash, item ids, quantities and amount.

- [ ] **Step 2: Apply.** `npm run db:migrate` → `applied 0017_store_register.sql`.

- [ ] **Step 3: Check `run_jobs` and `home` still match their originals** apart from the added keys: `diff <(sed -n '/CREATE FUNCTION api.home/,/END \$\$/p' db/migrations/0009_home.sql) <(sed -n '/FUNCTION api.home/,/END \$\$/p' db/migrations/0017_store_register.sql)` shows only the new lines.

- [ ] **Step 4: Smoke (Review Focus 1–3) in psql, `BEGIN … ROLLBACK`:** kid makes a pay code; register charges it → `ok`; the same code with a new idempotency key → `code_used`. Parent sends a store request; `UPDATE store_sales SET expires_at = now() - interval '1 s'` as postgres; kid accepts → `request_expired`, no ledger rows. Item with stock 1: kid buys (no commit in a second psql session holding the lock) while the register charges it → second gets `out_of_stock` once the first commits.

- [ ] **Step 5: Commit** `feat(db): register charges, pay codes, NFC cards and store requests`

---

### Task 5: Server

**Files:**
- Modify: `server/src/routes/rpc.js`, `server/src/app.js`, `server/src/errors.js` (only if new codes need non-400 statuses), `README.md`
- Create: `server/src/routes/storePhotos.js`

**Interfaces:**
- Consumes: Task 2–4 function signatures.
- Produces: RPCs (argument lists = the `p_` names without the prefix): `store, store_sale, save_store_item, reorder_store_items, archive_store_item, buy_item, mark_handed_over, refund_sale, sales, create_pay_code, pay_code, register_charge_code, register_charge_card, register_request, respond_store_request, cancel_store_request, add_store_card, update_store_card, remove_store_card, verify_pin`. Routes `POST /api/families/:familyId/store-items/photo` (multipart `photo`, parent only, returns `{ok, photo_path}`) and `GET /api/families/:familyId/store-items/:itemId/photo` (any active member).

- [ ] **Step 1: Add the functions to `FUNCTIONS`** under a `// Store` comment, and widen the array check to arrays of ≤ 50 elements that are all numbers or all strings.
- [ ] **Step 2: Write `storePhotos.js`** reusing the chore pipeline from `photos.js` (same Multer limits, `fileTypeFromBuffer`, Sharp re-encode but max 800px). Upload path `store/<familyId>/<uuid>.jpg` (the item may not exist yet; the item stores the path). Parent check: `SELECT internal.is_parent($1)` via `asUser`. View: `SELECT photo_path FROM store_items WHERE id=$1 AND family_id=$2` via `asUser` (RLS decides). `Cache-Control: private, max-age=3600`.
- [ ] **Step 3: Mount** in `app.js` next to `photosRouter`. Check: `node --check` on the three files; start the server (`cd server && npm run dev`) and `curl -s -XPOST localhost:8787/api/rpc/store -H 'X-Dev-User: nobody' -H 'content-type: application/json' -d '{}'` returns a JSON error, not `unknown_function`.
- [ ] **Step 4: README**: add the store RPCs and photo routes to the API section.
- [ ] **Step 5: Commit** `feat(server): store RPCs and item photos`

---

### Task 6: Web — kid side (shop, orders, pay code, store requests)

**Files:**
- Modify: `web/src/lib/api.js`, `web/src/lib/errors.js`, `web/src/components/Shell.jsx`, `web/src/SignedInApp.jsx`, `web/src/pages/home/RequestsSection.jsx`, `web/src/pages/home/HomePage.jsx`, `web/src/pages/home/ActivityList.jsx`
- Create: `web/src/pages/store/StorePage.jsx` (switches on role), `web/src/pages/store/ShopView.jsx`, `web/src/pages/store/BuyModal.jsx`, `web/src/pages/store/OrdersList.jsx`, `web/src/pages/store/PayCodeModal.jsx`, `web/src/pages/store/ItemTile.jsx`, `web/src/pages/store/ItemPhoto.jsx`, `web/src/pages/store/saleText.js`

**Interfaces:**
- Consumes: Task 5 RPCs; `usePin().askPin`, `useAction`, `newIdempotencyKey`, `Modal`, `QrPanel` pattern, `useFamily().version`.
- Produces: `api.uploadItemPhoto(familyId, file) → {photo_path}`, `api.itemPhotoBlob(familyId, itemId) → Blob`; `<ItemTile item onClick disabled/>`, `<ItemPhoto familyId item className/>` (emoji fallback); `saleText.js`: `saleTitle(sale)`, `statusLabel(sale)` (`'Waiting for a parent' | 'Handed over' | 'Refunded'`); route `/store`; Shell tab "Store" (lucide `ShoppingBag`) between Chores and Kids, with badge `home.to_hand_over_count` for parents.

- [ ] **Step 1: errors.js** — messages: `out_of_stock` "Sold out" (+detail), `price_changed` "The price just changed. Take another look.", `item_not_found` "That item isn't in the store anymore.", `code_invalid` "That code expired. Ask for a new one.", `code_used` "That code was already used.", `card_not_found` "This card isn't set up.", `card_frozen` "This card is frozen.", `over_card_limit` "Over this card's limit" (+detail), `card_in_use` "That card is already set up.", `request_closed` "This request is closed.", `request_expired` "This request expired.", `sale_not_pending`, `sale_not_paid`, `already_refunded` "Already refunded.", `not_kid` "Only kids can buy.".
- [ ] **Step 2: Kid shop** — grid of `ItemTile`s ("N left", sold-out disabled), tap → `BuyModal` (quantity 1–10 stepper, total, Buy → `askPin` → `buy_item` with `expected_price_cents` and a key memoized on `[item_id, quantity]`; on `price_changed` reload `store`). Success shows a receipt ("Ask a parent for it"). Below: "Your orders" (`OrdersList`, `statusLabel`).
- [ ] **Step 3: Pay at store** — Home kid action "Pay at store" (lucide `ScanLine`) → `askPin` → `create_pay_code` → `PayCodeModal` showing `kinomy://pay?code=<code>` as a large QR, kid name, 60 s countdown, "New code" when expired. On every `useFamily().version` bump, call `pay_code`; when `used`, switch to the receipt.
- [ ] **Step 4: Store requests** — `RequestsSection` renders `home.store_requests` above member requests: "Store · <memo>", amount, Pay (`askPin` → `respond_store_request accept`) / Decline.
- [ ] **Step 5: ActivityList** — `store_purchase` shows "Store" with a `ShoppingBag` avatar and the memo; `store_refund` "Store refund".
- [ ] **Step 6: Verify** `cd web && npm run lint && npm run build` → no errors (existing two react-refresh warnings allowed).
- [ ] **Step 7: Commit** `feat(web): kid store, pay codes and store requests`

---

### Task 7: Web — parent store (to hand over, items, sales, cards)

**Files:**
- Create: `web/src/pages/store/ParentStoreView.jsx`, `web/src/pages/store/ItemEditorModal.jsx`, `web/src/pages/store/SalesList.jsx`, `web/src/pages/store/SaleModal.jsx`, `web/src/pages/store/CardsSection.jsx`

**Interfaces:**
- Consumes: Task 6 components and `saleText.js`; RPCs `store`, `save_store_item`, `reorder_store_items`, `archive_store_item`, `mark_handed_over`, `refund_sale`, `sales`, `update_store_card`, `remove_store_card`.

- [ ] **Step 1: ParentStoreView** — header with **Open register** (`pillClass` link to `/register`); `Segmented` tabs: To hand over (count) · Items · Sales · Cards.
- [ ] **Step 2: To hand over** — oldest first; row: kid avatar, memo, amount, age (`relative`); **Handed over** button; tap row → `SaleModal` (lines, status, Refund → `askPin` → `refund_sale`).
- [ ] **Step 3: Items** — list with up/down reorder (`reorder_store_items` with the full new order), Add/Edit in `ItemEditorModal` (name, emoji input or photo upload via `uploadItemPhoto`, price `AmountInput`, stock field blank = unlimited, `Toggle` "Kids can buy from their phone"), Archive with confirm.
- [ ] **Step 4: Sales** — "Today $X" from `today_cents`; kid filter (`Segmented` of "All" + kids from `home.members`); paged by `before_seq` with "Load more"; row → `SaleModal`.
- [ ] **Step 5: Cards** — list (kid, "•••• 1A2B", cap, frozen); edit cap (`AmountInput`), Freeze toggle, Remove. Empty state: "Add cards from the iPhone app."
- [ ] **Step 6: Verify** `npm run lint && npm run build`.
- [ ] **Step 7: Commit** `feat(web): parent store, sales history and cards`

---

### Task 8: Web — register

**Files:**
- Create: `web/src/pages/register/RegisterPage.jsx`, `web/src/pages/register/Cart.js` (pure cart reducer), `web/src/pages/register/Keypad.jsx`, `web/src/pages/register/QrScanner.jsx`, `web/src/pages/register/RequestWait.jsx`, `web/src/pages/register/RegisterReceipt.jsx`
- Modify: `web/src/SignedInApp.jsx` (route `/register` outside `Shell`, parents only), `web/package.json` (`qr-scanner`), `server/src/web.js` only if the scanner's worker is blocked by CSP

**Interfaces:**
- Consumes: RPCs `store`, `register_charge_code`, `register_request`, `cancel_store_request`, `store_sale`, `verify_pin`; `usePin().askPin`.
- Produces: `Cart.js`: `cartReducer(state, action)` with actions `add(item)`, `remove(item_id)`, `setQty(item_id, n)`, `clear()`; `cartTotal(state)`; `cartArgs(state) → {item_ids, quantities, amount_cents}`.

- [ ] **Step 1: Layout** — full-viewport, no Shell. Left: `Segmented` Items | Keypad; items grid (all active items) or keypad (`centsToInput`-style digits, optional note). Right (bottom sheet on narrow screens): cart lines with steppers, Total in Bricolage, buttons **Scan code** and **Request**. Must work on a tablet in portrait and landscape (Tailwind `md:`/`lg:` grid, `landscape:` variants).
- [ ] **Step 2: Scan code** — `QrScanner.jsx` wraps `qr-scanner` (`new QrScanner(video, onDecode, {preferredCamera:'environment', returnDetailedScanResult:true})`), stops after the first decode. Call `register_charge_code` with a key made when the scanner opens; on error show it and allow rescanning with a **new** key.
- [ ] **Step 3: Request** — kid picker (kids from `home.members`), `register_request`, then `RequestWait` ("Waiting for Jake…", Cancel → `cancel_store_request`); on each `version` bump fetch `store_sale`; `handed_over` → receipt, `declined/expired/canceled` → message and back to the cart.
- [ ] **Step 4: Receipt** — big ✓, kid name, total; auto-clear the cart after 4 s or on tap.
- [ ] **Step 5: Lock** — the only exit is **Close register** → `askPin(pin => rpc('verify_pin', …))` → navigate `/store`. Register `beforeunload` prompt while the cart is non-empty. Hide the browser back: `useBlocker` from react-router when not unlocked.
- [ ] **Step 6: Verify** `npm run lint && npm run build`; load `/register` in the dev server with a dev-key build and confirm the camera starts without CSP errors in the console (if blocked, add the needed source to `securityHeaders()` and note it in `docs/decisions.md`).
- [ ] **Step 7: Commit** `feat(web): register with QR pay codes and store requests`

---

### Task 9: iOS — models, kid shop, pay code, store requests

**Files:**
- Modify: `ios/Kinomy/Networking/Models.swift`, `ios/Kinomy/Networking/APIClient.swift`, `ios/Kinomy/Features/MainTabView.swift`, `ios/Kinomy/Features/Home/HomeView.swift`, `ios/Kinomy/Features/Home/RequestsSection.swift`, `ios/Kinomy/Features/Home/ActivitySection.swift`
- Create: `ios/Kinomy/Features/Store/StoreView.swift` (role switch), `ShopView.swift`, `BuySheet.swift`, `PayCodeView.swift`, `ItemTile.swift`

**Interfaces:**
- Consumes: Task 5 RPCs and routes; existing `PinCoordinator`, `QRCodeView` (from `Onboarding/QRCode.swift`), `Theme`.
- Produces: `StoreItem`, `StoreSale`, `StoreSaleLine`, `StoreCard`, `StoreSnapshot` (`items, hasCards, toHandOver, myOrders, cards`), `SalesPage`, `PayCode` Codable structs (snake_case like the rest); `Home` gains optional `toHandOverCount: Int?` and `storeRequests: [StoreSale]?`; `APIClient` methods named after each RPC (`store(familyID:)`, `buyItem(…)`, `createPayCode(…)`, `payCode(…)`, `respondStoreRequest(…)`, etc.), item photo upload/download; error messages identical to Task 6 Step 1.

- [ ] **Step 1: Models + APIClient** as above.
- [ ] **Step 2: Store tab** replaces `ComingSoonView`; kid shop, buy sheet (PIN via `PinCoordinator`), orders, "Pay at store" on Home → `PayCodeView` (QR, countdown, screen brightness to 1.0 while shown and restored on dismiss, refresh on realtime).
- [ ] **Step 3: Store requests** in `RequestsSection`; activity labels for `store_purchase` / `store_refund`.
- [ ] **Step 4: Verify** what can be checked here: `grep` that every new `APIClient` method name matches an RPC in `server/src/routes/rpc.js`. Note in the commit body that it is unbuilt.
- [ ] **Step 5: Commit** `feat(ios): kid store, pay codes and store requests`

---

### Task 10: iOS — parent store, register, Core NFC

**Files:**
- Create: `ios/Kinomy/Security/NFCReader.swift`, `ios/Kinomy/Features/Store/ParentStoreView.swift`, `ItemEditorView.swift`, `SalesView.swift`, `CardsView.swift`, `RegisterView.swift`, `RegisterCart.swift`
- Modify: `ios/Kinomy/App/Kinomy.entitlements` (`com.apple.developer.nfc.readersession.formats` = `["TAG"]`), `ios/project.yml` (Info.plist `NFCReaderUsageDescription`: "Tap a kinomy card to pay at the family store."), `ios/README.md`

**Interfaces:**
- Consumes: Task 9 models/APIClient; `QRScannerView` (existing).
- Produces: `NFCReader.readUID() async throws -> String` (uppercase hex, from `NFCTagReaderSession(pollingOption: .iso14443)`, `.miFare(tag).identifier`; alert message "Hold the card near the top of the iPhone"); `NFCReader.isAvailable` (`NFCTagReaderSession.readingAvailable`).

- [ ] **Step 1: Parent store** — same sections as Task 7 (To hand over, Items with photo picker, Sales, Cards). Cards: **Add card** → pick kid → cap (default $5) → `NFCReader.readUID()` → `add_store_card`; **Replace** = remove then add for the same kid.
- [ ] **Step 2: Register** — `fullScreenCover`, Items | Keypad, cart, then **Tap card** (shown only if `NFCReader.isAvailable && snapshot.hasCards`) → `register_charge_card`; **Scan code** → `QRScannerView` → `register_charge_code`; **Request** → `register_request` + waiting view. Exit only via PIN (`verify_pin`). `UIApplication.shared.isIdleTimerDisabled = true` while open.
- [ ] **Step 3: Docs** — `ios/README.md`: NFC capability, entitlement, testing with a physical iPhone and NTAG215 stickers.
- [ ] **Step 4: Commit** `feat(ios): parent store, register and NFC cards`

---

### Task 11: Docs and handoff

**Files:**
- Modify: `docs/decisions.md`, `docs/android-handoff.md`, `docs/kinomy-design.md` (§7.1: link to the spec)

- [ ] **Step 1: decisions.md** — "Store and register (2026-12-03)": the owner decisions (kids buy on phone, charged now + hand over; tablets use web register) and the designer's calls listed in the spec.
- [ ] **Step 2: android-handoff.md** — an appended "Project 2 addendum" section: the new RPCs, screens to mirror from `ios/Kinomy/Features/Store/`, NFC via `NfcAdapter.enableReaderMode` (Android *can* read NFC, so the Android register should offer Tap card too), pay code QR, store requests.
- [ ] **Step 3: Commit** `docs: record store decisions and Android addendum`
