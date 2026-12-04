# kinomy Project 2: Store, register, NFC — design

Status: draft for approval, 2026-12-03. Extends [kinomy-design.md §7.1](../../kinomy-design.md). Calls marked
**(my call)** were made by the designer and can be overruled; everything else was decided with the owner.

## 1. What this is and why

Project 1 gave kids money to earn, send and save. Project 2 gives them something to **spend it on**: a family store
that parents run. Parents stock it with real things and privileges (a candy bar, 30 minutes of screen time, picking
dinner), price them in kinomy dollars, and sell them. Spending is what makes the money mean something, and a
Square-style register makes buying feel like a real purchase, not a chore chart.

Success: a parent can set up a store in a couple of minutes, a kid can buy something from their own phone or at
the "counter", and the parent always knows what they owe a kid and what was sold.

## 2. Goals, non-goals, anti-goals

**Goals**
- Parents manage store items (name, emoji or photo, price, optional stock, phone-buyable switch).
- **Kids buy from their own phone** (owner decision). The money is **charged immediately** and the order goes on
  the parents' **"To hand over"** list (owner decision).
- A **register** on a parent's iPhone or the web (a tablet uses the web register in its browser; owner decision):
  items grid with a cart, or a keypad for any amount.
- Three ways to pay at the register: **NFC card** (iPhone register only), **QR pay code**, **payment request**.
- Refunds, a sales history for parents, and receipts in both feeds.

**Non-goals (this project)**
- Android (it picks this up later from the API; the handoff prompt gets a Project 2 addendum then).
- Partial refunds, discounts, coupons, sales tax, tips, categories, item variants.
- Kids running their own stores or selling to each other.
- A web NFC reader (browsers mostly can't read NFC).

**Anti-goals (failure even if it works)**
- Money moving anywhere but inside a Postgres `api.*` function (breaks the ledger guarantees).
- A register that lets whoever is holding the parent's tablet send money or change settings.
- A kid being charged twice for one tap, scan or button press.
- A kid paying for something that was never delivered with no way for the parent to see or fix it.

## 3. Constraints and things we found

- The ledger is immutable and double-entry (`db/migrations/0002_ledger.sql`). A refund is a **new transaction**,
  never an edit. Kid accounts can't go below zero (CHECK); the treasury can.
- Every money function follows the pattern in `0004_payments.sql`: who → validate → PIN (wrong PIN *returned*, not
  raised) → idempotency (`internal.idem_begin/idem_finish`) → lock accounts, check rules, post, notify → result.
- `txn_kind` must grow: `ALTER TYPE public.txn_kind ADD VALUE` (two new values, below). `ADD VALUE` can't be used in
  the same transaction it's added in; the migration runner must allow that (separate migration file or commit).
- Realtime and push are driven by `internal.notify` (writes a notification and `pg_notify`s). The register and the
  kid's pay-code screen need to react within a second or two, so sale state changes must emit events too.
- Photos: the chore-photo pipeline (Multer → Sharp re-encode to JPEG, EXIF stripped → BunnyCDN, served through the
  API after a visibility check) already exists in `server/src/routes/photos.js`.
- **NFC card IDs are not secret.** A card's UID can be read by any phone and some cards can be cloned. For pretend
  money that's acceptable, but it's why NFC taps are capped and freezable rather than trusted.
- **Core NFC** on iPhone needs the NFC entitlement and `NFCTagReaderSession`; it reads ISO 14443 tag identifiers
  (most stickers and cards). It cannot be built or tap-tested from this Linux machine.
- The web app runs same-origin with a strict CSP; camera access needs no CSP change, but any QR-scanning worker must
  be loadable under `worker-src blob:` / `script-src 'self'` (bundle it, no CDN).

## 4. Approaches considered

1. **Money logic in Postgres functions, Express stays a thin RPC layer (chosen).** Same as Project 1: new tables
   and `api.*` functions, then routes, web, iOS. The ledger, PIN checks, idempotency, RLS and realtime come along for
   free, and Android later only needs the API.
2. **Order/cart logic in Node, Postgres only posts the final transfer.** Easier to write in JS, but splits a sale
   across two systems: stock, sale status and the money could disagree after a crash, and it breaks the rule that
   money only moves inside Postgres. Rejected.
3. **Reuse `money_requests` / `api.charge` for everything (no store tables).** Fastest, but loses items, stock,
   hand-over tracking and refunds, and register requests would count toward the kid's daily send limit. Rejected.

The owner agreed there was one sensible way (approach 1).

## 5. The design

### 5.1 Items (parents only)

- Fields: name (≤ 40 chars), emoji **or** photo, price (integer cents, > 0, ≤ $1,000), optional stock (null = ∞),
  **"Kids can buy from their phone"** switch (default on, my call), active/archived.
- Items are **archived, not deleted** (sales point at them). Archived items disappear from the shop and register.
- Stock goes down by the quantity sold and back up on refund. Stock can't go below zero: a sale that needs more than
  is left fails with `out_of_stock` (with how many are left). Parents can edit stock at any time.
- Photos reuse the chore pipeline, stored under `store/<family>/<item>/<uuid>.jpg`, visible to every member of the
  family (kids need to see them in the shop), served through the API. **(my call)**
- Order of items: parents can reorder (a `sort_order` integer); default newest last. **(my call)**

### 5.2 Kid shop (kid's phone and web)

- Shows active items with the phone switch on, price, and "N left" when stock is set; sold-out items stay visible
  but disabled. **(my call)**
- **Buy one item at a time** with a quantity stepper (1–10). No phone cart. **(my call: keeps the flow to two taps
  and a PIN; the register has the cart.)**
- Buy → confirm sheet ("Candy bar ×1, $1.00") → PIN → charged now. The request carries the **price the kid saw**;
  if the parent changed it meanwhile the server fails with `price_changed` and the app reloads the item. **(my call)**
- The sale is created with status **`to_hand_over`**. Parents get a notification ("Jake bought Candy bar — hand it
  over"). The kid gets a receipt and the order shows under **"Your orders"** with its status: *Waiting for a parent*,
  *Handed over*, or *Refunded*.
- Frozen wallet → `wallet_frozen`. Not enough cash → `insufficient_funds`.

### 5.3 Parent store screen

- **To hand over**: kid orders not yet handed over, oldest first, with a count badge on the Store tab. Each row:
  *Handed over* (no PIN) or *Refund*.
- **Items**: add, edit, reorder, archive.
- **Sales**: history of all sales (shop and register), newest first, paged like activity, with today's total.
  Filter by kid. **(my call)**
- **Cards** (iPhone only for adding): list NFC cards, per-tap cap, freeze, replace, remove.
- **Open register** button.

### 5.4 The register (parent's iPhone or the web)

```
 ┌────────────────────────────────────────────┐
 │ Register                    Items | Keypad │
 │ ┌──────┐ ┌──────┐ ┌──────┐    Cart         │
 │ │ 🍫   │ │ 📺   │ │ 🍕   │    Candy  ×2 $2 │
 │ │$1.00 │ │$2.00 │ │$5.00 │    30 min ×1 $2 │
 │ └──────┘ └──────┘ └──────┘    ───────────  │
 │                                Total  $4.00 │
 │                  [ Tap card ] [ Scan ] [ Request ] │
 └────────────────────────────────────────────┘
```

- **Tablets use the web register** in the browser (owner decision). The iOS app stays iPhone-only; no iPad
  layouts. The web register's layout must work well on a tablet in landscape and portrait.
- Two modes: **Items** (grid + cart, any active item including ones not phone-buyable) and **Keypad** (any amount
  with an optional note, one line).
- Then one of three payments:
  - **NFC card** (iPhone register only): tap a card → charged at once, no PIN, if the total is within the card's
    **per-tap cap** and the card isn't frozen.
  - **QR pay code**: the register opens its camera and scans the code on the kid's phone → charged at once (the kid
    already entered their PIN to show it).
  - **Request**: pick the kid → "Pay $4.00 at the store?" pops up on their phone; they approve with their PIN or
    decline. The register waits on a "Waiting for Jake…" screen and can cancel.
- After payment the register shows a big receipt (kid, total, ✓) for a few seconds, then clears the cart.
- Register sales are **handed over at the counter**: they're created `handed_over`, never on the to-hand-over list.
- **Register lock (my call):** opening the register puts the device in a full-screen mode with no navigation.
  Leaving it requires the **parent's PIN** (verified by the server). This is a client-side lock, but it stops a kid
  at the family tablet from wandering into Send. The register needs no PIN per sale.

### 5.5 Paying with a QR code (kid's phone)

- Home → **Pay at store** → PIN → a full-screen QR code with a 60-second countdown and the kid's name. Brightness
  up on phones. **(my call)**
- The code is random (≥ 128 bits, base64url), stored **hashed**, valid **60 seconds, once**, for one kid in one
  family. Showing a new code voids the previous one.
- Encoded as `kinomy://pay?code=<code>` so a random camera app can't do anything with it but our register.
- When the register uses it, the kid's screen switches to the receipt (realtime event).
- Frozen kid: showing a code is refused with `wallet_frozen`. **(my call: fail early)**

### 5.6 Payment requests from the register

- A **store request** is a sale in status **`awaiting_payment`**. It is not a `money_requests` row (those are
  member-to-member and count toward the daily limit). It appears in the kid's incoming requests section, labeled
  as from the store, with the items listed. **(my call)**
- The kid approves (PIN) → charged; or declines. The register can cancel. Requests **expire after 5 minutes**
  (checked when touched, and swept by the existing 15-minute pg_cron job). **(my call)**
- Stock is checked and taken **when the kid pays**, not when the request is sent. **(my call: an abandoned request
  never holds stock.)**

### 5.7 NFC cards

- A card is any NFC sticker or card. Adding: Store → Cards → Add → pick the kid → tap the card on the iPhone.
- Stored as a **hash of the UID** (SHA-256 with a per-family salt), unique per family; the last 4 hex digits are
  kept for display. **(my call)**
- Each card has a **per-tap cap**, required, default **$5.00** **(my call)**, and can be **frozen**. *Replace*
  removes the old card and starts adding a new one for the same kid. A kid can have more than one card.
- A tap on an unknown, frozen or removed card fails with `card_not_found` / `card_frozen` without revealing which
  kid it belonged to.
- **NFC appears on the register only on iPhone, and only when the family has at least one active card.** No family
  setting. **(my call)**

### 5.8 Refunds

- Any sale that was paid (shop or register) can be refunded **in full** by a parent, with the **parent's PIN**.
  Partial refunds are out of scope.
- A refund posts a new `store_refund` transaction (treasury → kid Cash), restocks every line that came from an item
  with stock, sets the sale to `refunded`, and notifies the kid. Works even if the kid's wallet is frozen (incoming
  money always works).
- A sale can be refunded once; a second attempt returns the first result (idempotency) or `already_refunded`.

### 5.9 Money rules

- Store spending moves **kid Cash → family treasury**, as one `store_purchase` transaction per sale.
- A **frozen wallet can't buy** anything (any method).
- Store spending **does not count toward the daily send limit** (that limit stays for sibling payments and accepted
  requests). NFC taps have their own per-tap cap.
- Kids can't go below zero (the ledger CHECK); a short balance fails with `insufficient_funds`.
- Parents can't buy from their own store. **(my call)**
- Every charge carries an idempotency key; the NFC tap and QR scan use a key generated by the register per payment
  attempt, so a double read or a retry charges once.

### 5.10 Data model (sketch; the builder owns details)

- `txn_kind` += `store_purchase`, `store_refund`.
- `store_items` (family, name, emoji, photo_path, price_cents, stock null|int ≥ 0, kid_can_buy, sort_order,
  archived_at, created_by).
- `store_sales` (family, kid membership, channel `shop|register`, method `phone|nfc|qr|request|null`, status
  `awaiting_payment|to_hand_over|handed_over|refunded|declined|canceled|expired`, total_cents, note,
  `transaction_id`, `refund_transaction_id`, `card_id`, created_by, created/paid/handed_over/refunded/expires
  timestamps).
- `store_sale_lines` (sale, item null for keypad, **snapshot** of name/emoji/unit price, quantity).
- `store_cards` (family, kid membership, uid_hash, uid_last4, per_tap_cap_cents, frozen, removed_at, created_by).
- `pay_codes` (family, kid membership, code_hash, expires_at, used_at, sale_id).
- RLS: parents see everything in their family; kids see active items, their own sales and lines, and nothing about
  cards or pay codes.
- `api.*` functions (names are the builder's): item CRUD/reorder/archive, `store` (read for shop/admin),
  `buy_item`, `create_pay_code`, `register_charge_code`, `register_charge_card`, `register_request`,
  `respond_store_request`, `cancel_store_request`, `mark_handed_over`, `refund_sale`, `sales` (paged), card
  add/update/freeze/remove, `verify_pin` (for leaving the register).
- `home` gains `to_hand_over_count` for parents and pending store requests for kids; `activity` shows
  `store_purchase` ("Store · Candy bar ×2") and `store_refund` rows.
- Realtime: sale status changes emit an event (via `internal.notify` to the people who need it, plus a plain
  `pg_notify` for the register's waiting screen) so the register and kid screens update live.

### 5.11 Where it shows up

| | Kid | Parent |
|---|---|---|
| iPhone | Shop tab, Your orders, Pay at store (QR), store requests in Requests | Store tab (to hand over, items, sales, cards), Register incl. NFC |
| Web | Shop, Your orders, Pay at store (QR), store requests | Store page, Register (QR via camera, requests) |
| Android | Shop, Your orders, Pay at store, store requests | Store tab, Register incl. NFC |

**Android compatibility (my call):** every API change is additive (new functions, new keys in `home` such as
`store_requests`, never changes to existing keys like `requests_incoming`), so the Android app in progress keeps
working. Until Android gets Project 2, an Android kid can't see store requests or show a pay code; at the register
they can only pay with an NFC card.

## 6. Build order

1. **DB migrations + pgTAP** additions in the existing style (only if the owner asks for tests — see §8).
2. **Server**: whitelist the new RPCs, item photo upload/view routes.
3. **Web**: kid shop, orders, pay code, store requests; parent store page, cards list (no adding), register with
   camera QR and requests, register lock.
4. **iOS**: the same, plus Core NFC for adding cards and tapping at the register. Compiles and runs only on a Mac;
   the code is written here and checked by the owner.
5. Docs: `decisions.md` entry, README API notes, and a Project 2 addendum for the Android handoff.

## 7. Left to the builder

- Exact table/column names, indexes, function signatures and error codes beyond those named here.
- Web QR scanning library (must bundle and run under the CSP; e.g. `qr-scanner` or `BarcodeDetector` with a
  fallback).
- How the register's waiting screen listens (a sale-specific realtime event vs. refetch on any family event).
- Visual design of the shop, store and register within Cobalt (pill buttons, 28px cards, Bricolage for totals).

## 8. Notes

- Per the owner's standing instructions, **no tests are written or run unless asked**. The design doc of Project 1
  asks for thorough ledger tests; they're worth adding for store purchases and refunds when the owner asks.
- Commits are semantic (`feat(db): …`, `feat(web): …`, `feat(ios): …`) and made as work progresses.
