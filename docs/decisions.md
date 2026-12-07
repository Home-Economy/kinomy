# Decisions log

Changes to, and calls made under, [kinomy-design.md](kinomy-design.md).

## 2026-12-03: No Supabase. Postgres + Express instead

The owner chose to build without Supabase. Mapping:

| Was (Supabase) | Now |
|---|---|
| Supabase Postgres + migrations in `supabase/migrations` | Postgres 17 in Docker (`db/`), SQL migrations in `db/migrations`, a small Node runner |
| Clerk third-party auth (`auth.jwt()->>'sub'`) | Express verifies the Clerk session token, then, per request transaction, sets `request.jwt.claims` and `SET LOCAL ROLE kinomy_user`. SQL reads the caller with `app.current_sub()` |
| Row-level security | Unchanged: RLS on every table, enforced for the `kinomy_user` role |
| `supabase test db` (pgTAP) | pgTAP run with `pg_prove` (`npm run test:db`) against a freshly migrated `kinomy_test` database |
| Realtime | WebSocket from Express, fed by Postgres `LISTEN/NOTIFY` |
| Edge Functions (Clerk webhook, password reset, sign-out-all, push) | Express routes and a worker |
| pg_cron | pg_cron (unchanged), calling plain SQL job functions that tests can call directly |
| Storage (chore photos) | Server disk (Docker volume), served through the API |
| supabase-swift / supabase-kt | Plain HTTP clients (URLSession / Ktor) talking to the Express API |

## 2026-12-03: Defaults confirmed with the owner

- Parents need their PIN to send to or charge a kid, like everyone else.
- The daily send limit covers a kid's payments to family members and requests they accept. It doesn't cover Cash ↔ Savings.
- A frozen wallet blocks everything outgoing except moving money into Savings. Incoming still works.
- Removing a kid: sweep the kid's balances back to the treasury, delete personal data (handle, name, photos, PIN, and the user row/Clerk user if they have no other family), and keep the ledger rows attached to an anonymized "removed member" membership so treasury totals stay correct.

## Builder's calls

- Interest: accrues daily in fractional cents (`numeric`), paid monthly rounded down to whole cents; the leftover fraction carries over to the next month.
- Chore repetition and allowance schedules use the family's time zone (`families.timezone`).
- Parent invites (sent by text) last 7 days; kid QR invites last 10 minutes.
- PIN is per membership (a kid in two families has two PINs), so a parent resetting it in one family never touches the other.
- Parents also need their PIN to approve a chore (it pays out) and to remove a kid.
- Parents can only reset the password of, or sign out, a login that isn't a parent anywhere: an adult's account can't be taken over by another family.
- Chore photos are re-encoded to JPEG (max 1600px, EXIF/location stripped), stored privately, and only served through the API after a visibility check.
- Money errors come back as stable codes (`insufficient_funds`, `daily_limit_exceeded`, …). PIN failures are returned (`{ok:false, error:'wrong_pin'}`) rather than raised, so the failed attempt is committed.
- Activity and notifications page by a sequence number, not a timestamp (several rows can share one timestamp).

## Kids set themselves up from a parent's QR (user decision, 2026-12-03)

The parent only shows a kid invite QR (Me → Kids → +). The kid's phone does not need
an account first:

1. "I'm a kid: scan" reads the code, and `POST /auth/invite-preview` shows which family it's from.
2. The kid picks a name and `$handle`. `POST /auth/kid-signup` checks the invite, name and handle
   (`service.check_kid_signup`), then creates the kid's Clerk login with no email and no password
   (a random, never-shown username, `private_metadata.kinomy_managed_kid = true`).
3. `service.redeem_invite_as_new_kid` uses up the invite. The server returns a 2-minute Clerk sign-in
   token, and the app redeems it with `signInWithTicket`.
4. The kid picks a PIN. If the database step fails, the server deletes the new login.

**Signed out or a new phone:** the parent shows a sign-in code (Kids → name → Sign-in code), and
`POST /auth/kid-login` trades it for a sign-in token.

- Sign-in codes last 10 minutes, work once, are stored hashed, and a new code replaces any older one.
- They are never issued for, or redeemed by, a login that is a parent anywhere.
- All `/auth/*` routes are limited to 30 requests per 15 minutes per IP.

**Second family:** the signed-in kid scans that family's invite (Join with a code).

**Self sign-up stays:** kids may still make their own account (Apple, Google or username) and
join with Join with a code.

The parent-entered setup (`service.create_kid`, migration 0012) was replaced by 0013 the same day.

**Clerk requirements:**
- Username enabled.
- Email *not* required.
- The Frontend API domain must resolve, because the app signs in through it.

## Web app (2026-12-03)

- Vite + React 19 + React Router 7 + Tailwind 4 SPA in `web/`, served by Express on the same origin (owner's stack;
  replaces Next.js in the design).
- Realtime from the browser: the Clerk token goes in `Sec-WebSocket-Protocol` (`kinomy, <token>`), not the URL, so it
  never lands in access logs.
- The web app does everything the phone app does in Project 1, including kid setup from an invite link and kid
  sign-in with a code (pasted or opened as a link). QR codes keep the `kinomy://` scheme; the web links are https.
- Removing a kid on the web also asks the parent to type the kid's handle, on top of the PIN.

## Store and register (Project 2, 2026-12-03)

Design: [superpowers/specs/2026-12-03-store-register-design.md](superpowers/specs/2026-12-03-store-register-design.md).

**Owner decisions**
- Kids can buy from their own phone, not only at a parent-run register.
- A phone purchase is charged at once and goes on the parents' "To hand over" list.
- Tablets use the web register in the browser; the iOS app stays iPhone-only.

**Designer's calls**
- Items: the "Kids can buy from their phone" switch defaults on; parents can reorder; photos go through the
  chore-photo pipeline and every family member can see them.
- Phone: one item at a time, quantity 1–10; the request carries the price the kid saw (`price_changed` otherwise).
  Sold-out items stay visible but disabled. Parents can't buy.
- Register: opening it locks the screen; leaving needs the parent's PIN (`verify_pin`). Register sales count as
  handed over. Store requests expire after 5 minutes and take stock only when paid; they are `store_sales` rows,
  not `money_requests`, so they don't count toward the daily send limit.
- QR pay codes: 60 seconds, once, hashed; a new code voids the old one; a frozen kid can't make one.
- NFC cards: the UID is stored as `sha256(family_id:UID)` plus its last 4 hex digits; default cap $5 a tap;
  several cards per kid; NFC shows on the iPhone register only when the family has a card.
- Refunds: full only, parent PIN, restock, and they reach a frozen wallet.
- API changes are additive (new `home` keys `to_hand_over_count` and `store_requests`), so the Android app keeps working.
- Web register: `qr-scanner` (its worker runs from a `blob:` URL, already allowed by the CSP). The back button is
  trapped with a history entry because the app uses `<BrowserRouter>` (no `useBlocker`).
- Android (2026-12-04):
  - The register, its checkout and the kid's pay code live in the ViewModel (`AppModel`), so rotating the
    phone keeps the register locked with its cart. Checkout calls run in the ViewModel's scope.
  - The checkout's idempotency key rotates when a store request ends unpaid (canceled, declined or expired), so
    another request or a card tap isn't refused as `idempotency_key_reused`. The iPhone `CheckoutView` does the
    same (2026-12-04).
  - The pay code countdown counts 60 s from when the code arrived (`SystemClock.elapsedRealtime()`), not the
    phone's wall clock against `expires_at`. The screen checks `pay_code` again on resume.
  - NFC uses reader mode, armed again on every resume because Android drops it when the activity pauses. Only the
    first UID of a read is used. When NFC is off, the app links to the NFC settings.
  - There's no screen pinning: the register lock is client-side, as on iOS.

## Trading (Project 3, 2026-12-03)

See the [trading design](superpowers/specs/2026-12-03-trading-design.md) for order and ledger rules.

**Owner decisions**

- Keep kinomy free for now. Start with the owner's family, with the owner accepting the use of Alpaca's free
  feed for that family. Stocks require an operator to enable them per family.
- Make US-listed stocks and ETFs searchable, including leveraged and inverse ETFs. Allocate the limited stock
  stream slots to open orders, shorts, longs and watchlists, then fill unused slots with popular symbols.
- Use TradingView Lightweight Charts on the web with kinomy's own indicators and drawing tools.
- Hold short-sale proceeds and require 50% cash margin for 150% initial coverage. Buy back below 120% coverage.
  The treasury absorbs any loss beyond the kid's margin.
- Keep trading rules and money movement in Postgres. Use pgTAP ledger tests and native Node concurrency tests.

**Design decisions**

- Use Alpaca IEX and Coinbase Exchange, with a separate single-instance market service. Crypto is long-only
  and trades around the clock. Stocks trade during the regular session. The stock catalog excludes OTC.
  Coinbase streams held, watched, ordered and popular products. Stock quotes can refresh by REST when viewed.
- Keep long cost basis and short margin in the Investing ledger account and quantities in positions. Trade
  directly from Cash. Round buy costs up and sale proceeds down. Reserve buying power in open orders.
- Support market, limit and stop orders with a PIN and idempotency key on placement. Cancellation needs no PIN.
  Dollar orders start at $1 and shorts use whole shares. Limit and stop orders expire after 30 days.
  Orders fill in full. Market fills wait for the feed to reach placement time and use the last trade within
  15 seconds, or the first trade afterward. Closed-session stock market orders wait for the open.
- Default trading on, shorting off and the investing cap to 50%. Price movement alone does not trigger cap
  enforcement. Trading or stock access can be switched to sell-only. A frozen wallet blocks new orders.
  Process splits, delistings and kid removals in the database. Dividends and borrow fees are outside v1.
- Rank siblings by time-weighted return. Portfolio snapshots support the iPhone chart. Use Swift Charts,
  Cobalt gain/loss colors and trade activity labels. The web desk saves drawings by user and symbol and layouts
  by user. The realtime socket relays prices at about one update per second per symbol.

**Implementation decisions**

- Clamp the equity of each short at zero for portfolio values, consistent with the treasury absorbing excess
  losses. Check wallet freeze at placement and subtract shares promised by open sell/cover orders. With stocks
  disabled, a kid with a holding can still see its detail and watchlist row and exit the position.
- Roll previous close on a new trading day's first observed trade, using New York dates for stocks and UTC
  for crypto. This uses the previous day's last observed trade. Dispatch fills by side so the shorts migration
  replaces only short, cover and margin functions. Keep ticks for two days, so an unprocessed crossing older
  than the retention window may be missed. Splits also rescale pre-split quote values.
- Use decimal strings for prices and change percentages. Include integer return basis points and an investing
  indicator in the leaderboard, plus trading status in the kid's Home summary.
- Keep orders and holdings in stream allocation after stock access is turned off. Read popularity ranks from
  the database. Preserve vendor number text with the Node 22 JSON reviver. Infer the ETF display label by name.
- Add a quote refresh route and order realtime events. Allow 96 KB request bodies for drawings capped at 64 KB.
  Carry instrument kind on the internal price relay for stock access checks.
- Reuse the web theme colors, FamilyProvider's socket and the Positions and Orders tables. Reference-count price
  subscriptions and restore them on reconnect. Draw all shapes in one chart primitive. Store drawing times in
  Unix seconds and interpolate across logical bar indexes, extrapolating beyond the last bar.
- Show Invest in both roles. Parents land on the leaderboard and open a kid's investing view from there.
  Web History shows finished orders. The portfolio value chart is on iPhone. Refresh a placed order on realtime
  events so the result can move past “Filling…” after it leaves Open Orders. Keep four panel settings in the
  saved layout even when fewer are shown and validate the layout when loading it.
- Keep cents in Swift Int to match Money.format. Use the iOS decimal keypad for order sizes. Accept decimal
  strings and JSON numbers in the Swift decoder and keep quote timestamps as strings.
- In the written ledger coverage, use an affordable fractional quantity for order expiry, separate symbols
  and crossing orders for fills within a fixed pgTAP transaction timestamp, and assert per-scenario short
  ledger deltas because those scenarios share one kid.

## Crypto can be shorted (user decision, 2026-12-06)

- Kids can short coins as well as stocks (migration 0033). This replaces "crypto is long-only". The margin rules are
  unchanged: 50% cash margin, bought back below 120% coverage, and the treasury absorbs any loss past the margin.
  Margin checks run on every ingested trade, so crypto shorts are watched around the clock.
- Crypto shorts and covers take fractional quantities (8 decimals), like crypto buys. A crypto short must be worth at
  least $1. Stock shorts stay whole shares. Coinbase products sync as shortable.
