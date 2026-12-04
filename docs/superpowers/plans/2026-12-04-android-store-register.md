# Android Store, Register and NFC Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring Project 2 (family store, kid shop, QR pay codes, store requests, parent store, register, NFC cards) to the Android app, matching the iPhone app.

**Architecture:** Client-only work in `android/`. The server and database are untouched: every store RPC and the item photo routes already exist. Screens mirror `ios/Kinomy/Features/Store/`. State that must survive rotation (the open register, its checkout, the shown pay code) lives in `AppModel` (an `AndroidViewModel`). Realtime events bump `AppModel.version` so open store screens refetch, the same way iOS uses `AppModel.version`.

**Tech Stack:** Kotlin, Jetpack Compose + Material 3, OkHttp, kotlinx.serialization (snake_case), CameraX + ML Kit (existing `ScannerScreen`), ZXing (existing `QrImage`), `android.nfc.NfcAdapter` reader mode.

**Spec:** `docs/superpowers/specs/2026-12-03-store-register-design.md`, plus the "Project 2 addendum" in `docs/android-handoff.md` and the "Store and register" section of `docs/decisions.md`. Reference implementation: `ios/Kinomy/Features/Store/*`, `ios/Kinomy/Features/Home/RequestsSection.swift`, `ios/Kinomy/Features/Home/HomeView.swift`, `ios/Kinomy/Security/NFCReader.swift`.

## Global Constraints

- **No tests are written or run** (owner's standing instruction). Each task is verified by `cd android && ./gradlew assembleDebug` → `BUILD SUCCESSFUL`, and by the manual check listed in the task when an emulator or device and the local backend are available.
- Never compute or move money on the client. Totals shown in the register are display only; the server recomputes and checks them.
- Money is integer cents as `Long`. Never use floats for money.
- A fresh idempotency key (`newIdempotencyKey()`) per user intent, reused on retry, replaced when the inputs change.
- Error codes map to the same human messages as `ios/Kinomy/Networking/APIClient.swift`.
- Don't change the server or database. If something is truly missing, stop and ask.
- Dark only, Cobalt tokens from `Theme.kt`, pill buttons, 28dp cards, Bricolage (`Display`) for totals.
- NFC appears on the register and in Cards only when the device has an NFC adapter **and** (`register`) `store.has_cards` is true.
- Commits are semantic, `feat(android): …` / `fix(android): …` / `docs: …`, one per task.

## Review Focus

1. **Rotation or activity recreation while the register is open.** The register must stay locked and keep its cart and any in-progress checkout (including a "Waiting for Jake…" request). Owned by Task 6: register state lives in `AppModel.register`, never in `remember`.
2. **A store request ends unpaid, then the parent tries again.** After a request is canceled, declined or expired, sending another request to the same kid or tapping a card must not replay the dead sale or fail with `idempotency_key_reused` (the server fingerprints the key with the method and cart). Owned by Task 6: rotate the checkout key whenever a request ends without payment. (The iOS `CheckoutView` keeps one key for the whole checkout and has this bug.)
3. **The phone has NFC but it's turned off.** "Tap a card" and "Add a card" must say "Turn on NFC" with a button to `Settings.ACTION_NFC_SETTINGS`, not wait forever. Owned by Task 5.
4. **One tap read twice.** Reader mode can deliver the same tag more than once. Only the first UID per read is used and only one charge call is in flight. Owned by Task 5 (`readCardUid` resumes once) and Task 6 (the checkout ignores taps while busy).
5. **The kid's phone clock is wrong or the app was in the background.** The pay code countdown counts 60 s from when the code arrived (`SystemClock.elapsedRealtime()`), not from the device wall clock against the server's `expires_at`, and the screen checks `pay_code` status when it resumes. Owned by Task 3.

---

### Task 1: Store models, API client and realtime version

**Files:**
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/Models.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/ApiClient.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/AppModel.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/FeatureUi.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/ChoresScreen.kt` (use the moved photo helpers)

**Interfaces:**
- Produces (Models.kt), all `@Serializable`, field names camelCase (snake_case on the wire), mirroring `ios/Kinomy/Networking/Models.swift` `// MARK: store`:
  - `data class StoreItem(itemId: String, name: String, emoji: String? = null, photoPath: String? = null, priceCents: Long, stock: Int? = null, kidCanBuy: Boolean, sortOrder: Int)` with `val soldOut: Boolean get() = stock == 0`
  - `enum class SaleStatus(val label: String)` with `@SerialName` values `awaiting_payment` "Waiting to be paid", `to_hand_over` "Waiting for a parent", `handed_over` "Handed over", `refunded` "Refunded", `declined` "Declined", `canceled` "Canceled", `expired` "Expired"
  - `data class SaleLine(itemId: String? = null, name: String, emoji: String? = null, unitPriceCents: Long, quantity: Int)`
  - `data class StoreSale(saleId: String, seq: Long, kid: MemberCard, channel: String, method: String? = null, status: SaleStatus, totalCents: Long, note: String? = null, memo: String? = null, lines: List<SaleLine>, createdAt: String, paidAt: String? = null, handedOverAt: String? = null, refundedAt: String? = null, expiresAt: String? = null, cardLast4: String? = null)` with `title` (= `memo ?: "Store"`), `emoji` (first line emoji), `methodLabel` (same strings as iOS: "Bought on their phone", "Card •••• 1234" / "Card", "Pay code", "Request", "Store")
  - `data class StoreCard(cardId: String, kid: MemberCard, uidLast4: String, perTapCapCents: Long, frozen: Boolean)`
  - `data class StoreSnapshot(items: List<StoreItem>, hasCards: Boolean, toHandOver: List<StoreSale>, myOrders: List<StoreSale>, cards: List<StoreCard>)`
  - `SalesPage(items: List<StoreSale>, todayCents: Long)`, `SaleResult(sale: StoreSale)`, `ItemSaved(itemId: String)`, `CardAdded(cardId: String)`, `PayCode(payCodeId: String, code: String, expiresAt: String)`, `PayCodeStatus(status: String, sale: StoreSale? = null)`
  - `Home` gains `toHandOverCount: Int? = null` and `storeRequests: List<StoreSale>? = null`
- Produces (ApiClient.kt): `suspend fun uploadItemPhoto(familyId: String, jpeg: ByteArray): String` (POST `/api/families/{familyId}/store-items/photo`, multipart field `photo`, `image/jpeg`, returns `photo_path`) and `suspend fun itemPhoto(familyId: String, itemId: String): ByteArray` (GET `/api/families/{familyId}/store-items/{itemId}/photo`).
- Produces (AppModel.kt): `var version: Int` (Compose state, read-only outside), incremented after `refresh()` for every realtime event of the selected family.
- Produces (FeatureUi.kt): `internal fun readPhoto(context: Context, uri: Uri): Bitmap` (the body of `ChoresScreen.readChorePhoto`, moved) and `internal fun Bitmap.uploadJpeg(maxSide: Int = 1200): ByteArray` (scale so the longest side ≤ `maxSide`, JPEG quality 80).

- [ ] **Step 1: Add the models above to `Models.kt`** and the two `Home` fields.
- [ ] **Step 2: Add the store error messages to `ApiError.message`.** Copy the 18 cases from `ios/Kinomy/Networking/APIClient.swift` (`not_kid` through `unsupported_image`, lines 49–65) verbatim, keeping `out_of_stock`'s "Sold out (detail)." and `over_card_limit`'s `detail ?: …` forms.
- [ ] **Step 3: Add `uploadItemPhoto` and `itemPhoto` to `ApiClient`**, following `uploadPhoto` / `photo`.
- [ ] **Step 4: Add `version` to `AppModel`**: in `startRealtime`, after `refresh()` for an event with `event.familyId == familyId`, do `version++`.
- [ ] **Step 5: Move the photo helpers** into `FeatureUi.kt` and make `ChoresScreen` call `readPhoto` / `uploadJpeg` (keep chores' current quality of 80; chores pass `maxSide = 2000` to keep current behavior).
- [ ] **Step 6: Build.** Run `cd android && ./gradlew assembleDebug`. Expected: `BUILD SUCCESSFUL`.
- [ ] **Step 7: Commit.** `git commit -m "feat(android): store models, item photo calls and realtime version"`

---

### Task 2: Shared store UI and the kid shop

**Files:**
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/StoreShared.kt`
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/ShopScreen.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/MainActivity.kt` (Store tab)

**Interfaces:**
- Consumes: Task 1 models, `ApiClient.itemPhoto`, `AppModel.version`.
- Produces (StoreShared.kt):
  - `class StoreModel { var data: StoreSnapshot?; var error: String?; suspend fun load(app: AppModel) }` (state via `mutableStateOf`)
  - `@Composable fun rememberStore(app: AppModel): StoreModel`: `LaunchedEffect(app.familyId, app.version) { model.load(app) }`
  - `@Composable fun ItemArt(app: AppModel, item: StoreItem, emojiSize: Int = 44, modifier: Modifier = Modifier)`: photo loaded through `itemPhoto` (keyed by `item.photoPath`), else emoji, else a bag icon on `Cobalt.Surface2`
  - `@Composable fun ItemTile(app: AppModel, item: StoreItem, badge: Int = 0, onClick: () -> Unit)`: square art, name, price in `Cobalt.AccentText`, "N left" / "Sold out" (loss color); disabled at 45% alpha when `soldOut`; accent count badge top-right when `badge > 0`
  - `@Composable fun SaleRow(sale: StoreSale, subtitle: String? = null, onClick: (() -> Unit)? = null, trailing: @Composable () -> Unit = { SaleAmount(sale) })`: default subtitle "`status.label` · relative time"; caramel subtitle when status is `TO_HAND_OVER` and no subtitle given
  - `@Composable fun SaleAmount(sale: StoreSale)`: struck through and muted when refunded
  - `@Composable fun StoreReceipt(sale: StoreSale, title: String = "Paid", note: String? = null)`: gain-colored ✓ circle, label, `Display(money(totalCents), 48)`, sale title, note
- Produces (ShopScreen.kt): `@Composable fun ShopScreen(app: AppModel)`.

- [ ] **Step 1: Write `StoreShared.kt`** with the components above.
- [ ] **Step 2: Write `ShopScreen.kt`**, mirroring `ios/Kinomy/Features/Store/ShopView.swift`:
  - Title "Store", a 2-column (adaptive, min 150dp) grid of `ItemTile`s for `data.items` (the server already returns only phone-buyable active items to kids). Empty: "The store is empty" / "Ask a parent to add something to buy."
  - "Your orders" section: `data.myOrders` as `SaleRow`s.
  - Tapping a tile opens a buy sheet (`ModalBottomSheet`): art, "`price` each", "N left", a quantity stepper 1…`min(10, stock ?: 10)`, "You have $X." (from `app.home.balances.cashCents`) or "Your wallet is frozen.", and a pill "Buy for $total".
  - Buy: `app.pins.withPin(me.membershipId, "Buy <name>[ ×q] for <total>")` → `call<SaleResult>("buy_item", family_id, item_id, quantity, expected_price_cents = item.priceCents, pin, idempotency_key)`. Key: one per (itemId, quantity, priceCents), kept in a `remember` map and dropped on success.
  - On `price_changed`, `item_not_found` or `out_of_stock`: show the error, reload the store and update the sheet's item from the fresh snapshot (close the sheet if the item is gone).
  - Success: `app.refresh()`, then the sheet shows `StoreReceipt(sale, "You paid", "Ask a parent for it. It's on their hand-over list.")` and a "Done" pill.
- [ ] **Step 3: Route the Store tab.** In `MainActivity`, `Tab.STORE -> if (app.isParent) ComingSoon(...) else ShopScreen(app)` (parents get their screen in Task 4).
- [ ] **Step 4: Build.** `./gradlew assembleDebug` → `BUILD SUCCESSFUL`.
- [ ] **Step 5: Manual check (if a backend is running).** As a kid: buy an item, see it in "Your orders" as "Waiting for a parent"; change the price on the web while the sheet is open, then buy → "The price just changed…" and the new price shows.
- [ ] **Step 6: Commit.** `git commit -m "feat(android): kid shop and orders"`

---

### Task 3: Pay at the store, store requests and activity labels

**Files:**
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/PayCodeScreen.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/AppModel.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/WalletScreen.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/MainActivity.kt`

**Interfaces:**
- Consumes: Task 1 `PayCode`, `PayCodeStatus`, `StoreSale`, `version`; Task 2 `StoreReceipt`.
- Produces (AppModel.kt): `var payCode: ShownPayCode?` (Compose state) with `data class ShownPayCode(val code: PayCode, val receivedAt: Long /* SystemClock.elapsedRealtime() */)`; `suspend fun showPayCode(): Boolean` (PIN titled "Show a code to pay at the store" → `create_pay_code` → sets `payCode`; returns false if canceled); `fun closePayCode()`. `select()` (family change) and `onSignedOut()` clear `payCode`.
- Produces (PayCodeScreen.kt): `@Composable fun PayCodeScreen(app: AppModel)`.

- [ ] **Step 1: Add `payCode`, `showPayCode`, `closePayCode` to `AppModel`.**
- [ ] **Step 2: Write `PayCodeScreen.kt`**, mirroring `PayCodeView.swift`:
  - Full screen with a close button. "Show this to the parent at the register." `QrImage("kinomy://pay?code=${code}")`, the kid's display name, a linear progress and "Works once · Ns left".
  - Seconds left = `60 - (elapsedRealtime() - receivedAt) / 1000`, ticking every 500 ms (Review Focus 5). At 0: QR faded and blurred, "This code expired." in loss color, and a "New code" pill that calls `showPayCode()`.
  - Brightness: set `window.attributes.screenBrightness = 1f` while shown and restore the previous value on dispose (`DisposableEffect`, via `LocalActivity.current`).
  - Used check: `LaunchedEffect(app.version, resumed)` calls `pay_code(family_id, pay_code_id)`; when `status == "used"` and `sale != null`, show `StoreReceipt(sale, "You paid")` and a "Done" pill. Also check on `Lifecycle.Event.ON_RESUME`.
  - Back closes it (`BackHandler { app.closePayCode() }`).
- [ ] **Step 3: Show it.** In `MainActivity`'s `when`, `app.payCode != null -> PayCodeScreen(app)` before the tabs, and hide the bottom bar while it's shown.
- [ ] **Step 4: Home button.** In `WalletScreen`, for kids only, add a secondary pill "Pay at the store" under Pay/Request (as `HomeView.payAtStore`), running `app.showPayCode()` in a `FeatureAction`. If the kid's wallet is frozen the server returns `wallet_frozen`; show it with `ErrorText`.
- [ ] **Step 5: Store requests in Requests.** In `WalletScreen`'s requests section, render `home.storeRequests` first, as `RequestsSection.swift` does: emoji, "The store asks for $X", the sale lines (`name ×q`), "Pay" and "Decline" pills.
  - Pay: `withPin(me, "Pay $X at the store")` → `respond_store_request(family_id, sale_id, accept = true, pin, idempotency_key)`, one key per `saleId`, kept until success. Then `app.refresh()` and show the wallet receipt "Paid at the store".
  - Decline: `run("respond_store_request", family_id, sale_id, accept = false)`, then `app.refresh()`.
  - Show the requests section when any of incoming, outgoing or store requests is non-empty.
- [ ] **Step 6: Activity labels.** In `activityTitle`: `store_purchase` → parent "<from> at the store", kid "Store"; `store_refund` → parent "Store refund to <to>", kid "Store refund". Show `item.memo` (refunds: with a leading "Refund: " removed) as the row's subtitle when present, matching `ActivitySection.swift` lines 77–125.
- [ ] **Step 7: Build.** `./gradlew assembleDebug` → `BUILD SUCCESSFUL`.
- [ ] **Step 8: Manual check.** As a kid, show a code, rotate the phone (code and countdown stay), scan it from the web register: the screen switches to the receipt within a second or two. Send a request from the web register: it appears under Requests; pay it with the PIN.
- [ ] **Step 9: Commit.** `git commit -m "feat(android): pay codes, store requests and store activity"`

---

### Task 4: Parent store: hand over, items, sales, refunds

**Files:**
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/ParentStoreScreen.kt`
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/ItemEditor.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/MainActivity.kt` (Store tab, badge)

**Interfaces:**
- Consumes: Task 1 (`uploadItemPhoto`, `readPhoto`, `uploadJpeg`), Task 2 (`StoreModel`, `rememberStore`, `ItemArt`, `SaleRow`, `SaleAmount`).
- Produces: `@Composable fun ParentStoreScreen(app: AppModel, openRegister: () -> Unit)` (the Cards section is a placeholder `Box` filled in by Task 5; `openRegister` is wired in Task 6, a no-op until then); `@Composable internal fun ItemEditor(app: AppModel, item: StoreItem?, close: () -> Unit)`; `@Composable internal fun SaleDetail(app: AppModel, sale: StoreSale, close: () -> Unit)`.

- [ ] **Step 1: Write `ParentStoreScreen.kt`**, mirroring `ParentStoreView.swift`:
  - Header "Store" with an "Open register" pill. A segmented control (Material 3 `SingleChoiceSegmentedButtonRow`) for **Hand over · Items · Sales · Cards**.
  - **Hand over:** `data.toHandOver` (the server returns them oldest first). Row subtitle "<kid> · $X · <relative time>", trailing "Handed over" pill → `run("mark_handed_over", family_id, sale_id)` then reload. Empty: "All handed over" / "When a kid buys something on their phone, it waits here until you give it to them."
  - **Items:** rows with art, name, "$X · N left / Sold out / Unlimited" and "Phone" when `kidCanBuy`. Tap opens `ItemEditor(item)`. An overflow menu per row with "Move up" / "Move down" (disabled at the ends) → `run("reorder_store_items", family_id, item_ids = reordered ids)`. "Add item" pill opens `ItemEditor(null)`. Empty: "Nothing for sale yet" / "Add treats, screen time or privileges, and price them in kinomy dollars."
  - **Sales:** "Today $X" from `todayCents`, a kid filter (`FeaturePicker`: "Everyone" + each kid from `home.members`), and the list paged by `sales(family_id, kid_id, before_seq, limit = 30)`. Load more when the last row shows and the last page was full. Reload page 1 when the filter or `app.version` changes. Row subtitle "<kid> · <methodLabel or "Refunded"> · <relative time>". Empty: "No sales yet" / "Sales from the shop and the register show up here."
  - Tapping any sale opens `SaleDetail`.
- [ ] **Step 2: Write `SaleDetail`**: the lines with quantities and unit prices, the total, "<status.label> · <methodLabel>", the paid time. Actions:
  - "Handed over" when `TO_HAND_OVER`.
  - "Refund $X" (destructive) when the status is `TO_HAND_OVER` or `HANDED_OVER`: `withPin(me, "Refund $X to <kid>")` → `call<SaleResult>("refund_sale", family_id, sale_id, pin, idempotency_key)`. Keep one key per sale for the screen's lifetime. Replace the shown sale with the result.
- [ ] **Step 3: Write `ItemEditor.kt`**, mirroring `ItemEditorView.swift`:
  - Name (trimmed, ≤ 40 chars).
  - An Emoji / Photo toggle. Emoji mode shows the iOS `suggestions` grid (6 columns, copy the list) plus an "Or any emoji" field. Photo mode uses `PickVisualMedia(ImageOnly)` → `readPhoto` → `uploadJpeg(1200)` → `uploadItemPhoto`, with a 4:3 preview and a spinner while uploading.
  - Price via `decimalCents`; enabled when > 0 and ≤ 100000.
  - Stock field ("Stock (blank = unlimited)", digits only, blank → null).
  - A "Kids can buy from their phone" switch, default on.
  - Save: `call<ItemSaved>("save_store_item", family_id, item_id, name, emoji (null in photo mode or when blank), photo_path (null in emoji mode), price_cents, stock, kid_can_buy, expected_stock = item?.stock)`.
  - Editing an existing item: a "Remove from store" destructive pill → `run("archive_store_item", family_id, item_id)`.
- [ ] **Step 4: Route and badge.** In `MainActivity`, `Tab.STORE -> if (app.isParent) ParentStoreScreen(app, openRegister = {}) else ShopScreen(app)`. For parents, wrap the Store tab icon in `BadgedBox` showing `home.toHandOverCount` when > 0.
- [ ] **Step 5: Build.** `./gradlew assembleDebug` → `BUILD SUCCESSFUL`.
- [ ] **Step 6: Manual check.** Add an item with a photo and one with an emoji, reorder them, and see the kid's shop follow. Buy as a kid: the badge appears and the order shows under Hand over. Mark it handed over, then refund it with the PIN: the kid's balance comes back and the stock goes back up.
- [ ] **Step 7: Commit.** `git commit -m "feat(android): parent store with hand-over, items, sales and refunds"`

---

### Task 5: NFC reader and the Cards section

**Files:**
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/NfcReader.kt`
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/CardsSection.kt`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/ParentStoreScreen.kt` (Cards placeholder → `CardsSection`)

**Interfaces:**
- Produces (NfcReader.kt):
  - `enum class NfcState { NONE, OFF, ON }`, `fun nfcState(context: Context): NfcState` (`NfcAdapter.getDefaultAdapter(context)`: null → NONE, `!isEnabled` → OFF)
  - `suspend fun readCardUid(activity: ComponentActivity): String`: enables `enableReaderMode` with `FLAG_READER_NFC_A or FLAG_READER_NFC_B or FLAG_READER_NFC_F or FLAG_READER_NFC_V or FLAG_READER_SKIP_NDEF_CHECK`, resumes **once** with `tag.id` as uppercase hex (`"%02X"` per byte, like `NFCReader.swift`), and ignores later callbacks. It must re-enable reader mode on `ON_RESUME` while still waiting (Android drops it on pause). It disables reader mode and removes the lifecycle observer on success and on cancellation. The callback runs off the main thread; resume the continuation safely from there.
  - `@Composable fun NfcOffNotice()`: "NFC is off" with a pill "Turn on NFC" that starts `Settings.ACTION_NFC_SETTINGS`
  - `@Composable fun TapCardPane(prompt: String, cancel: () -> Unit)`: an NFC icon with a pulsing ring, the prompt ("Hold the card to the back of the phone."), and a "Cancel" secondary pill
- Produces (CardsSection.kt): `@Composable fun CardsSection(app: AppModel, cards: List<StoreCard>, reload: suspend () -> Unit)`.

- [ ] **Step 1: Manifest.** Add `<uses-permission android:name="android.permission.NFC" />` and `<uses-feature android:name="android.hardware.nfc" android:required="false" />`.
- [ ] **Step 2: Write `NfcReader.kt`** as above. Get the activity with `LocalActivity.current as ComponentActivity`.
- [ ] **Step 3: Write `CardsSection.kt`**, mirroring `CardsSection.swift`:
  - The list: "<kid>'s card", "•••• last4[ · Frozen]", "$X a tap".
  - `NfcState.NONE`: "This phone can't read NFC cards." and no Add button. Cards can still be edited.
  - Empty list: "No cards yet" / "Kids can tap an NFC card or sticker on your phone to pay at the register, no PIN needed. Each tap is capped."
  - **Add a card** sheet: "Whose card" picker (kids from `home.members`), "Limit per tap" money field (default 500 cents, must be > 0), and a "Tap the card" pill. When NFC is OFF, show `NfcOffNotice()` instead of the pill. Tapping shows `TapCardPane`, awaits `readCardUid`, then `call<CardAdded>("add_store_card", family_id, kid_id, card_uid, per_tap_cap_cents)`. Cancel cancels the read job.
  - **Card detail** sheet: the limit field, a "Frozen" switch, a Save pill → `run("update_store_card", family_id, card_id, per_tap_cap_cents, frozen)`.
    - "Replace card": remove the card, then open Add with the same kid and limit preselected.
    - "Remove card" (destructive): `run("remove_store_card", family_id, card_id)`.
  - After each change, call `reload()`.
- [ ] **Step 4: Swap the Cards placeholder** in `ParentStoreScreen` for `CardsSection(app, data.cards) { model.load(app) }`.
- [ ] **Step 5: Build.** `./gradlew assembleDebug` → `BUILD SUCCESSFUL`.
- [ ] **Step 6: Manual check (phone with NFC).** Add a card for a kid; adding the same card again → "That card is already set up." With NFC off in Settings, Add shows "Turn on NFC". Hold the card on the phone, press Home, return, then hold it again: it still reads.
- [ ] **Step 7: Commit.** `git commit -m "feat(android): NFC card reader and store cards"`

---

### Task 6: The register

**Files:**
- Create: `android/app/src/main/java/com/jiayangchen/kinomy/RegisterScreen.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/AppModel.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/MainActivity.kt`
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/QrCodes.kt` (`KinomyLink.PayCode`)
- Modify: `android/app/src/main/java/com/jiayangchen/kinomy/WalletScreen.kt` (make `AmountPad` internal)

**Interfaces:**
- Consumes: Task 2 (`rememberStore`, `ItemTile`, `StoreReceipt`), Task 5 (`nfcState`, `readCardUid`, `TapCardPane`, `NfcOffNotice`), existing `ScannerScreen`, `AmountPad` (make it `internal` in `WalletScreen.kt`), `PinCoordinator.withPin`.
- Produces (RegisterScreen.kt):
  - `data class RegisterCart(val lines: List<Line> = emptyList())` with `data class Line(val item: StoreItem, val quantity: Int)`, `total: Long`, `count: Int`, `quantity(item): Int`, `add(item): RegisterCart`, `set(item, quantity): RegisterCart` (clamped to `0…min(99, item.stock ?: 99)`; 0 removes the line), `refresh(items: List<StoreItem>): RegisterCart` (keep quantities, take new prices, drop missing items), `args(): List<Pair<String, Any?>>` = `item_ids`, `quantities`, `amount_cents = total`, `note = null`
  - `enum class CheckoutStep { CHOOSE, TAP, PICK, WAITING, PAID }`
  - `data class Checkout(val args: List<Pair<String, Any?>>, val totalCents: Long, val step: CheckoutStep = CheckoutStep.CHOOSE, val sale: StoreSale? = null, val key: String = newIdempotencyKey(), val error: String? = null, val busy: Boolean = false)`
  - `class RegisterSession` with Compose-state fields `keypad: Boolean`, `cart: RegisterCart`, `amountText: String = "0"`, `note: String`, `checkout: Checkout?`
  - `@Composable fun RegisterScreen(app: AppModel)`
- Produces (AppModel.kt): `var register: RegisterSession?` (Compose state), `fun openRegister()`, `fun closeRegister()`. `select()` (family change) and `onSignedOut()` set it to null.

- [ ] **Step 1: Add the register session to `AppModel`** (Review Focus 1: it survives rotation because the ViewModel does).
- [ ] **Step 2: Write `RegisterScreen.kt`**, mirroring `RegisterView.swift`:
  - **Header:** "Register" (`Display(26)`), an Items | Keypad segmented control, and a lock button.
  - **Items:** an adaptive grid (min 104dp) of `ItemTile`s for all active items. A tile shows stock minus what's in the cart and a badge with the cart quantity; a tap adds 1. Below the grid, the cart lines with −/+ steppers. Empty: "No items yet" / "Add items in Store → Items, or use the keypad."
  - Whenever `store.data.items` changes, apply `cart.refresh(items)`.
  - **Keypad:** the amount in `Display(64)` from `amountText` (≤ 6 digits, ≤ 2 decimals, the same rules as `RegisterView.apply`), a centered "What's it for? (optional)" note field, and `AmountPad`.
  - **Charge bar:** "Charge $X", or "N · Charge $X" with a non-empty cart; disabled at $0. Pressing it sets `checkout = Checkout(args, total)`. Keypad args: `item_ids = null`, `quantities = null`, `amount_cents`, `note` trimmed or null.
  - **Lock:** `BackHandler(enabled = true)` and the lock button both run `withPin(me, "Close the register")` → `run("verify_pin", family_id, pin)` → `app.closeRegister()`. Keep the screen on with `view.keepScreenOn = true` while composed.
- [ ] **Step 3: Write the checkout** (a full-screen pane over the register when `checkout != null`; Back goes back one step, as `CheckoutView.back`):
  - **CHOOSE:** `Display(money(total), 56)`, the error, then:
    - "Tap a card", primary, only when `nfcState != NONE && store.data.hasCards`. When NFC is OFF, show `NfcOffNotice()` in its place.
    - "Scan pay code", which opens `ScannerScreen`.
    - "Send a request", which goes to PICK.
    - The hint "The kid opens Home → Pay at the store to show a code."
  - **TAP:** `TapCardPane("Hold the card to the back of the phone. $X")`, with a job running `readCardUid`.
    - Then `call<SaleResult>("register_charge_card", *args, family_id, card_uid, idempotency_key = key)`.
    - While `busy`, ignore further reads (Review Focus 4).
    - Cancel cancels the job and returns to CHOOSE.
  - **Scan:** the scanned text must parse as `kinomy://pay?code=<code>`. Add `KinomyLink.PayCode` to `QrCodes.kt` with the same code regex, but don't route it in `receiveLink`. Otherwise show "That isn't a kinomy pay code."
    - A valid code calls `call<SaleResult>("register_charge_code", *args, family_id, code, idempotency_key = key)`.
  - **PICK:** "Who's paying?" with the kids from `home.members` (avatar initial, name, `$handle`). A tap calls `call<SaleResult>("register_request", *args, family_id, kid_id, idempotency_key = key)` and goes to WAITING with the returned sale.
  - **WAITING:** "Waiting for <kid>…", "They'll get “Pay $X?” on their phone.", a spinner and a "Cancel request" pill.
    - On every `app.version` change, and once just after `sale.expiresAt`, call `store_sale(family_id, sale_id)`.
    - `HANDED_OVER` → PAID.
    - `AWAITING_PAYMENT` → keep waiting.
    - Any other status: error "<kid>'s request was <label lowercased>.", go to CHOOSE **with a new key** (Review Focus 2).
    - Cancel: `run("cancel_store_request")`. If that fails, read `store_sale`, and if it's `HANDED_OVER` go to PAID (the kid won the race). Otherwise go to CHOOSE with a new key.
  - **PAID:** `StoreReceipt(sale, "<kid> paid")` and a "Next sale" pill. After 5 s, or on the pill: clear the cart, amount and note, and set `checkout = null`.
  - **Errors:** show the API message on CHOOSE. On `price_changed`, `item_not_found` or `out_of_stock`, reload the store. A failed charge keeps the same key, because the server rolled it back.
- [ ] **Step 4: Wire it in.** In `MainActivity`, `app.register != null -> RegisterScreen(app)` comes before the tab content, and the bottom bar is hidden while it's open. Pass `openRegister = app::openRegister` to `ParentStoreScreen`.
- [ ] **Step 5: Build.** `./gradlew assembleDebug` → `BUILD SUCCESSFUL`.
- [ ] **Step 6: Manual check.**
  - Open the register, add items and rotate: the cart and lock remain, and Back asks for the PIN.
  - Charge by scanning a kid's pay code.
  - Send a request, cancel it, then send it again to the same kid: a new request arrives on the kid's phone.
  - Send a request, have the kid decline, then tap a card: it charges.
  - Tap a card for more than its limit: "That's over this card's limit."
- [ ] **Step 7: Commit.** `git commit -m "feat(android): register with cart, keypad, NFC, pay codes and requests"`

---

### Task 7: Docs

**Files:**
- Modify: `android/README.md` (screen-to-file table, NFC note)
- Modify: `docs/decisions.md` (Android addendum to the store section)
- Modify: `docs/superpowers/specs/2026-12-03-store-register-design.md` §5.11 (Android row: "Shop, Your orders, Pay at store, store requests" / "Store tab, Register incl. NFC")

- [ ] **Step 1: README.** Add rows:
  - Kid shop and orders: `ShopScreen.kt`
  - Pay codes: `PayCodeScreen.kt`
  - Parent store, items and sales: `ParentStoreScreen.kt`, `ItemEditor.kt`
  - NFC cards: `CardsSection.kt`, `NfcReader.kt`
  - Register: `RegisterScreen.kt`
  - Shared store UI: `StoreShared.kt`

  Add one line on NFC: the reader is optional, and the register shows "Tap a card" only with a reader and at least one card.
- [ ] **Step 2: decisions.md.** Under "Store and register", add the Android decisions in the file's existing style:
  - The register, checkout and pay code state lives in the ViewModel, so rotation keeps the lock.
  - The checkout key rotates when a request ends unpaid.
  - The pay code countdown uses elapsed time, not the wall clock.
  - Reader mode is re-armed on resume.
  - There is no screen pinning: the register lock is client-side, as on iOS.
- [ ] **Step 3: Commit.** `git commit -m "docs: record Android store decisions"`
