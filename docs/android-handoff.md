# Prompt: build the kinomy Android app

Copy everything below the line into the other agent.

---

You're building the **native Android app for kinomy**, in `android/` of the repo at `~/code/kinomy`. kinomy is a
pretend-money family economy: parents are the bank (unlimited money), and teens (13–15) earn from chores, get an
allowance, pay each other, request money and save for interest. The backend, the iPhone app and the web app already
exist. Your job is the Android equivalent of **Project 1 (Core)**, at the same feature level as the iPhone app.

## Read first (in this order)

1. `docs/kinomy-design.md`: the product. You're building §6, "Project 1: Core". Read §1–3 for the tone: it must feel
   like Cash App, not a kids' app.
2. `docs/decisions.md`: calls made since the design. It covers the backend (Postgres + Express, not Supabase), how
   kids set up from a QR code, and PIN rules.
3. `README.md`: how the backend fits together and how to run it locally.
4. `server/src/routes/rpc.js`: **the complete API**. Every function and the arguments it takes. Also
   `server/src/routes/kidLogin.js` (signed-out kid routes), `server/src/routes/admin.js` (parent actions on a kid's
   login), `server/src/routes/photos.js` (chore photos), `server/src/realtime.js` (WebSocket), and
   `server/src/errors.js` (error codes → HTTP status).
5. **The iPhone app (`ios/Kinomy/`) is your reference implementation.** Mirror its screens, flows, copy and behavior
   on Android:
   - `Networking/Models.swift`: the exact JSON shapes (snake_case on the wire)
   - `Networking/APIClient.swift`: calls, and the human messages for every error code
   - `State/AppModel.swift`: the app state machine (loading → needsFamily → needsPin → ready), family switching,
     invite handling
   - `Security/`: the PIN keypad, biometric unlock of the PIN, and the coordinator that asks for a PIN and retries
     after a wrong one
   - `Features/*`: every screen
   - `Theme/Theme.swift`: the Cobalt design tokens (copy the colors exactly)

   The web app (`web/src/`) does the same things in React. It's the quickest place to see a whole flow in one file
   (for example `web/src/pages/home/MoneyFlow.jsx`, `web/src/pages/kids/KidDetail.jsx`).

## Stack (decided)

- Kotlin, **Jetpack Compose**, Material 3 (dark theme only), `minSdk` 26, latest stable AGP, Kotlin and Compose BOM.
  Gradle Kotlin DSL with a version catalog.
- **Clerk Android SDK** (`com.clerk:clerk-android`) for auth. Use the `clerk-android` skill if you have it. Clerk
  holds the session. Every API call sends `Authorization: Bearer <Clerk session token>`.
- Plain HTTP to our API: **Ktor client** (or OkHttp + kotlinx.serialization). **No Supabase SDK.**
- kotlinx.serialization with snake_case. Money is **integer cents** (`Long`) everywhere. Never use floats for money.
- WebSocket for realtime: OkHttp or Ktor. Connect to `/realtime` with the `Authorization` header. Events look like
  `{type, id, family_id}`. On an event for the selected family, refetch home and activity. Send the text `refresh`
  after joining a family.
- QR codes: CameraX + ML Kit barcode scanning to scan, and ZXing (or similar) to show one.
- Biometrics: `androidx.biometric`, plus a Keystore-encrypted PIN, the way `ios/Kinomy/Security/PinVault.swift` does
  it. Biometrics only unlock the stored PIN; the **server always verifies the PIN**.
- Push: register the FCM token with `register_device(platform: "android", push_token)`. The server's FCM sender is
  a stub for now, so wire the client side only. Make it degrade gracefully when `google-services.json` is missing.
- Package/applicationId: `com.jiayangchen.kinomy`. API base URL from `BuildConfig`: debug
  `http://10.0.2.2:8787` (emulator → host), release `https://api.kinomy.jiayangchen.com`. Clerk publishable key from
  `local.properties` or Gradle properties, never hard-coded in source. (The iOS xcconfig has the same public key.)

## Must match the iPhone app

- **Auth:** a custom Clerk sign-in and sign-up flow (email/password, username/password, Google), styled in Cobalt.
- **Kid flows (no account needed first):**
  - "I'm a kid: scan" scans the parent's invite QR (`kinomy://join?token=…`).
    1. `POST /auth/invite-preview {token}` shows the family name.
    2. The kid picks a name and `$handle`.
    3. `POST /auth/kid-signup {token, display_name, handle}` returns `{ticket}`.
    4. Sign in with the Clerk **ticket** strategy.
    5. The kid sets a PIN.
  - Kid sign-in on a new phone: scan the parent's sign-in QR (`kinomy://kid-login?code=…`).
    `POST /auth/kid-login {code}` returns `{ticket}`; sign in with the ticket.
  - Also accept the https forms of both links (`https://<host>/join?token=`, `https://<host>/kid-login?code=`),
    and a pasted code.
- **Deep links:** `kinomy://join` and `kinomy://kid-login`. Keep an invite token across sign-up and app restarts
  (up to 7 days), like `PendingInvite` in `AppModel.swift`.
- **Families:** create a family, join with an invite, and a family switcher. Each family has separate balances, PIN
  and handle.
- **PIN:** a 4-digit PIN set per family. It's required for pay, charge, accepting a request, moving money out of
  Savings, approving a chore, and removing a kid.
  - On `wrong_pin` (`attempts_left`), shake and keep the keypad open.
  - On `pin_locked`, show the 15-minute lockout.
- **Money:**
  - Kids: Pay and Request.
  - Parents: Send and Charge, with ∞ instead of a balance, plus "printed so far" from `treasury_cents`.
  - A note with emoji, a receipt screen, and incoming and outgoing requests (pay, decline, cancel).
  - An activity feed paged by `before_seq`.
  - **A fresh idempotency key per user intent, reused on retry, and replaced when the inputs change.**
- **Savings:** move in (no PIN) and out (PIN). Show the rate and the interest accrued this month.
- **Chores:**
  - Parent: create (once, daily, or weekly with days; assigned or open; due date or time), review (photo, note),
    approve and pay (PIN), send back with a note, and archive.
  - Kid: claim, then mark done with an optional photo. Upload the photo first (multipart field `photo`), then call
    `submit_chore` with the returned `photo_path`.
  - Photos are private: load them through the API with the bearer token.
- **Kids (parents only):**
  - A list with balances, and Add a kid, which shows the kid invite QR (10-minute countdown).
  - Per kid: allowance (weekly, biweekly or monthly), daily send limit, freeze, PIN reset, sign-in code QR, reset
    password, sign out everywhere, and remove (PIN).
- **Settings:**
  - Family name, time zone and savings rate (parents).
  - Invite a parent, change PIN, account (Clerk), and sign out.
- **Alerts:** the notification list, marked read on open, with an unread badge.
- **Look:**
  - Dark only, using Cobalt from `Theme.swift`: bg `#0B0D14`, surface `#161A26`, surface2 `#232A3B`, accent
    `#3366FF`, accent text `#7B9BFF`, gain `#34D399`, loss `#F87171`, caramel `#D9833F` (mascot only).
  - Fonts: Bricolage Grotesque ExtraBold for display and balances, Inter for everything else. The TTFs are in
    `ios/Kinomy/Resources/Fonts/` (OFL licenses included).
  - Pill buttons and 28dp cards. Bo the bull: `BoPose` / `Bo()` in `Mascot.kt`, art in
    `res/drawable-nodpi/bo_<pose>.webp`, built from `assets/bo` by `node scripts/bo-assets.mjs`. The launcher
    icon still uses the `bo.xml` placeholder (built from `assets/bo-placeholder.svg`).
  - Material 3 conventions (bottom nav, sheets, predictive back, edge-to-edge) styled consistently. Polish is a
    requirement, not a later pass.

## Rules

- **Never compute or move money on the client.** All money rules live in Postgres `api.*` functions. The app only
  sends requests and shows results.
- Error codes come back as `{ok:false, error, detail?, attempts_left?}`. Map them to the same human messages as
  `APIError.errorDescription` in `APIClient.swift`.
- **Don't change the server or database** unless something is truly missing for Android. If it is, keep the change
  minimal, explain it, and commit it separately as `feat(server)` or `feat(db)`.
- Teens are minors: no analytics, ads or tracking SDKs, and no extra personal data.
- Don't write or run tests unless asked. Make sure `./gradlew assembleDebug` succeeds.
- Commit as you go with semantic messages (`feat(android): …`, `fix(android): …`, `chore(android): …`), in small
  logical steps like the iOS history (`git log --oneline -- ios`).
- At the end, write `android/README.md`: build steps, Clerk dashboard setup for Android (the native app registration
  for Google sign-in, SHA-256 fingerprints), the FCM setup, and the screen-to-file layout.

## Running the backend locally

```sh
npm install && (cd server && npm install)
npm run db:up && npm run db:migrate
cp server/.env.example server/.env   # Clerk keys go here
(cd server && npm run dev)           # API on :8787 (the emulator reaches it at 10.0.2.2:8787)
```

---

## Project 2 addendum: store, register, NFC

Do this after Core works. Read `docs/superpowers/specs/2026-12-03-store-register-design.md` and the "Store and
register" section of `docs/decisions.md`. Mirror `ios/Kinomy/Features/Store/` (and `web/src/pages/store/`,
`web/src/pages/register/`).

- **API** (all in `server/src/routes/rpc.js`, under `// Store`): `store`, `store_sale`, `sales`, `save_store_item`,
  `reorder_store_items`, `archive_store_item`, `buy_item`, `mark_handed_over`, `refund_sale`, `create_pay_code`,
  `pay_code`, `register_charge_code`, `register_charge_card`, `register_request`, `respond_store_request`,
  `cancel_store_request`, `add_store_card`, `update_store_card`, `remove_store_card`, `verify_pin`. Item photos:
  `POST /api/families/:familyId/store-items/photo` (multipart `photo`) and `GET …/store-items/:itemId/photo`.
- `home` now also has `to_hand_over_count` (parents) and `store_requests` (kids): show the Store tab badge, and
  store requests in the Requests section (Pay with PIN, or Decline).
- Realtime sends `{type: "store_sale", …}` events; refetch the store screen, a pay-code screen and the register's
  waiting screen on any event for the family (iOS uses `AppModel.version`).
- **Kids:** shop (one item, quantity 1–10, PIN, `expected_price_cents`), "Your orders", and Home → "Pay at the
  store": PIN → `create_pay_code` → full-screen QR of `kinomy://pay?code=<code>` with a 60 s countdown, screen
  brightness up, switching to a receipt when `pay_code` says `used`.
- **Parents:** Store tab with To hand over / Items / Sales / Cards, and a full-screen register (Items grid + cart,
  or keypad) that pays by NFC card, scanned pay code, or request. Leaving the register needs `verify_pin`; keep the
  screen on while it's open.
- **NFC:** Android can read NFC, so the Android register should offer "Tap a card" too. Use
  `NfcAdapter.enableReaderMode` (flags `FLAG_READER_NFC_A | FLAG_READER_NFC_B | FLAG_READER_NFC_F | FLAG_READER_NFC_V`),
  read `tag.id` as uppercase hex, and send it as `card_uid`. Add cards the same way (Store → Cards → Add).
  Hide NFC when the device has no reader or `store.has_cards` is false.
- Idempotency: a new key per scan, tap or request; reuse it only for a retry of the same attempt.

---

## Project 3 addendum: investing

Read the [trading design](superpowers/specs/2026-12-03-trading-design.md) and the trading section of
[decisions.md](decisions.md). Mirror the kid screens in `ios/Kinomy/Features/Invest/` and the parent controls
in `ios/Kinomy/Features/Parent/KidInvestingView.swift`.

- **Kid Invest tab.** Show portfolio value and history with scrubbing, buying power, holdings, watchlist,
  symbol search and details, the order ticket, open and finished orders, and the family leaderboard.
  Show the investing summary on Home and trade, margin-call and close-out labels in Activity.
- **Order ticket.** Support dollars or quantity where the instrument and side allow it. Review the order,
  ask for the PIN, and show “Filling…” while the order is open. Keep one idempotency key per order attempt
  and reuse it for retries. Allow canceling an open order without a PIN.
- **Parent flow.** Show the family leaderboard and a per-kid view with portfolio, orders, trading and shorting
  switches, and the investing-cap slider.
- **RPCs.** Use `market_status`, `market_search`, `instrument`, `portfolio`, `kid_portfolio`,
  `portfolio_history`, `watchlist`, `set_watchlist`, `place_order`, `cancel_order`, `orders`,
  `leaderboard` and `set_trading_controls`. Read the parameter lists in
  [rpc.js](../server/src/routes/rpc.js) and the Swift API client. Pass integer cents for money and decimal
  strings for quantities and limit/stop prices. Decode decimal price and quantity fields without binary
  floating-point conversion for order submission. Chart values can convert at the rendering boundary.
- **Charts.** Use Vico or Compose Canvas for the scrub charts. Request `GET /api/market/bars` with
  `family_id`, `symbol` and `range` (1D, 1W, 1M, 3M, 1Y, 5Y or ALL). Bars use Unix seconds in `t`
  and decimal OHLCV fields. Use `GET /api/market/quote` with `family_id` and `symbol` for stock quote refresh.
- **Realtime.** Send `{"type":"subscribe","family_id":"<uuid>","symbols":["BTC-USD"]}` on the existing
  authenticated socket. Handle price messages with `symbol`, `price`, `time` and `prev_close`. Send
  `unsubscribe` when a symbol is no longer shown and restore active subscriptions on reconnect. The socket
  accepts up to 50 symbols. Refetch affected order and portfolio views on family order or transaction events.
