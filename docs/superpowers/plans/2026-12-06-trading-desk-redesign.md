# Trading Desk Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One-click trading with Max sizing, server-side auto-sell / loss-limit exits, a TradingView-style position box and draggable order lines on the chart, and a TradingView-level drawing toolset.

**Architecture:** All money and order logic stays in Postgres (`api.*` / `internal.*`), reached through the Express RPC whitelist. Exits are ordinary `sell`/`cover` limit+stop orders tagged with `exit_role` and an `oco_group`, created and kept in sync by `internal.try_fill`. A 15-minute unlock token replaces the per-trade PIN. On the web, a small per-symbol "trade plan" store links the ticket and a new chart overlay primitive; saved drawings stay in the existing `DrawingManager`.

**Tech Stack:** PostgreSQL (plpgsql, pgcrypto), Express 4 (ESM), React 19, Tailwind 4, lucide-react, Lightweight Charts 5.

**Spec:** `docs/superpowers/specs/2026-12-06-trading-desk-redesign-design.md`

## Global Constraints

- Owner rule: **do not write or run tests** (unit, integration, browser). Verification = migrations apply cleanly, `npm run lint` and `npm run build` pass in `web/`. This overrides TDD steps.
- Commit after each task with a semantic message (`feat(db): …`, `feat(web): …`, `fix: …`).
- Money is bigint cents; prices/quantities cross the API as decimal strings (`internal.dec`, `internal.parse_decimal`).
- Shorts and covers are whole shares.
- Every changed/new RPC is listed in `server/src/routes/rpc.js` `FUNCTIONS`.
- `pin` keeps working on `place_order` (iOS `ios/Kinomy/Networking/APIClient.swift` calls it).
- Unlock lasts exactly **15 minutes** from PIN entry, not extended by activity; token kept in memory only.
- Non-exit limit/stop orders still expire after 30 days; exit orders have `expires_at IS NULL`.
- Saved drawings from before this change must load unchanged (missing `style` → defaults). Drawings payload stays ≤ 64 KB.
- Follow `docs/kinomy-design.md` and the chart theme in `web/src/pages/invest/chart/ChartPanel.jsx`; use the frontend-design skill for Tasks 6, 7 and 11.

## Review Focus

Reviewers check these by reading the code (no tests, per owner rule):

1. **Exit filling while its sibling or the position changes in the same tick** — one exit fills, the sibling must end `canceled` with reason `oco`, never also fill; check lock order in `try_fill` (order → member's exit orders → position).
2. **Manual partial sell/cover with exits open** — allowed regardless of exits (exits ignored in `pending_close_qty`); after it fills, exits shrink to the remaining size, or cancel with `position_closed` at zero.
3. **Entry fills already past its stop/target** — exits are still created with `armed_at = now()` and fire on the next tick; no exit fills at a historical price.
4. **`modify_order` re-pricing** — sets `armed_at = now()` so the new price never fills against ticks from before the move; reserve delta checked against buying power + old reserve and the investing cap.
5. **Expired unlock mid-session** — server returns `unlock_expired`, the client drops the token and shows the PIN pad once, then retries the same call; a drag that hits this snaps back if the PIN is cancelled.

---

## Phase 1 — Database

### Task 1: Trading unlock

**Files:**
- Create: `db/migrations/0029_trading_unlock.sql`
- Modify: `server/src/routes/rpc.js` (FUNCTIONS)
- Modify: `web/src/lib/errors.js` (copy for `unlock_expired`)

**Interfaces:**
- Produces:
  - table `public.trading_unlocks (token_hash bytea PRIMARY KEY, membership_id uuid NOT NULL REFERENCES memberships ON DELETE CASCADE, expires_at timestamptz NOT NULL, created_at timestamptz NOT NULL DEFAULT now())`, index on `membership_id`.
  - `api.unlock_trading(p_family_id uuid, p_pin text) RETURNS jsonb` → `{ok:true, unlock_token text, expires_at}` or the `verify_pin` error object. Kid only (`kid_only`). Deletes the member's expired rows. Token = `encode(gen_random_bytes(24),'hex')`, stored as `digest(token,'sha256')`, `expires_at = now() + interval '15 minutes'`.
  - `api.lock_trading(p_family_id uuid, p_unlock_token text) RETURNS jsonb` → deletes that row, `{ok:true}`.
  - `internal.trade_auth(me public.memberships, p_pin text, p_unlock_token text) RETURNS jsonb` → `NULL` when authorized; `{ok:false, error:'unlock_expired'}` when a token is given but not found/expired; otherwise `internal.verify_pin(me.id, p_pin)`.
  - RPC entries: `unlock_trading: ['family_id','pin']`, `lock_trading: ['family_id','unlock_token']`.

- [ ] **Step 1:** Write the migration with the table, three functions, and `GRANT EXECUTE … TO kinomy_user` for the two `api` functions.
- [ ] **Step 2:** Add the RPC entries and the error copy `unlock_expired: 'Your trading unlock ran out. Enter your PIN again.'`.
- [ ] **Step 3:** Run `npm run db:up && npm run db:migrate`. Expected: `applied 0029_trading_unlock.sql`.
- [ ] **Step 4:** Commit `feat(db): 15-minute trading unlock token`.

### Task 2: Exit engine

**Files:**
- Create: `db/migrations/0030_trading_exits.sql`

**Interfaces:**
- Produces on `public.orders`:
  - `exit_role text CHECK (exit_role IN ('take_profit','stop_loss'))`, `oco_group uuid`,
  - `entry_take_profit numeric(20,8) CHECK (> 0)`, `entry_stop_loss numeric(20,8) CHECK (> 0)` (exits waiting on an unfilled entry; only on `buy`/`short`),
  - `armed_at timestamptz NOT NULL DEFAULT now()`, backfilled `= placed_at`,
  - `CHECK (exit_role IS NULL OR (expires_at IS NULL AND quantity IS NOT NULL AND oco_group IS NOT NULL))`,
  - index `orders_exits_idx (membership_id, instrument_id) WHERE exit_role IS NOT NULL AND status = 'open'`.
- `internal.fill_price(o)` — `CREATE OR REPLACE` from the **0028** version, changing only the limit and stop branches to use `tk.trade_time > o.armed_at` instead of `o.placed_at`.
- `internal.pending_close_qty(...)` — `CREATE OR REPLACE`, adding `AND exit_role IS NULL`.
- `internal.check_exits(p_long boolean, p_ref numeric, p_tp numeric, p_sl numeric) RETURNS void` — long: `tp > ref`, `sl < ref`; short: `tp < ref`, `sl > ref`; nulls skipped; else `internal.fail('invalid_exit')`.
- `internal.set_exits(p_member uuid, p_instrument uuid, p_tp numeric, p_sl numeric) RETURNS void` — closes the member's open exits on the instrument with `close_order(id,'canceled','replaced')`; if a position exists and either price is non-null, inserts one order per non-null price sharing a new `oco_group`: side `sell` (long) / `cover` (short), `quantity = abs(pos.quantity)`, take-profit `type='limit', limit_price=tp`, stop-loss `type='stop', stop_price=sl`, `reserve_cents = 0`, `expires_at = NULL`, `armed_at = now()`; `orders_signal(o,'placed')` each.
- `internal.sync_exits(p_member uuid, p_instrument uuid) RETURNS void` — no position, or position sign no longer matches the exit side → `close_order(id,'canceled','position_closed')`; else sets `quantity = abs(pos.quantity)` where different.
- `internal.try_fill(p_order_id)` — `CREATE OR REPLACE` from its latest definition (0023), with these changes only:
  1. After locking `o`: `PERFORM 1 FROM orders WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id AND exit_role IS NOT NULL AND status = 'open' ORDER BY id FOR UPDATE;` (lock order: order → exits → position).
  2. After the `UPDATE … status = 'filled'`: if `o.exit_role IS NOT NULL`, close every other open order in `o.oco_group` with reason `oco`.
  3. Then, if `o.entry_take_profit` or `o.entry_stop_loss` is non-null, `internal.set_exits(o.membership_id, o.instrument_id, o.entry_take_profit, o.entry_stop_loss)` (replaces any existing pair — owner's decision); then always `internal.sync_exits(o.membership_id, o.instrument_id)`.
  4. Kid notification title: `'Auto-sell hit'` for `take_profit`, `'Loss limit hit'` for `stop_loss`, else `'Order filled'`; kind stays `order_filled`.
- `internal.cancel_reason_text(p_reason)` — `CREATE OR REPLACE` adding `oco`, `replaced`, `position_closed` phrases (read the current one first to match style).

- [ ] **Step 1:** Write the migration (columns, backfill, constraint, index, then functions in the order above).
- [ ] **Step 2:** Read `internal.margin_check` (0024) and confirm it already cancels open `cover` orders before closing the short — exits on shorts are covers, so they get `margin_call`. No change unless it doesn't.
- [ ] **Step 3:** `npm run db:migrate`. Expected: `applied 0030_trading_exits.sql`.
- [ ] **Step 4:** Commit `feat(db): auto-sell and loss-limit exits with one-cancels-other`.

### Task 3: Order API — exits, modify, Max, reads

**Files:**
- Create: `db/migrations/0031_trading_order_api.sql`
- Modify: `server/src/routes/rpc.js`
- Modify: `web/src/lib/errors.js`

**Interfaces:**
- Consumes: Task 1 `internal.trade_auth`; Task 2 `check_exits`, `set_exits`, columns.
- Produces:
  - `DROP FUNCTION api.place_order(uuid,text,text,text,bigint,text,text,text,text,text)`; new `api.place_order(p_family_id uuid, p_symbol text, p_side text, p_type text, p_amount_cents bigint, p_quantity text, p_limit_price text, p_stop_price text, p_pin text, p_idempotency_key text, p_unlock_token text, p_size_pct integer, p_take_profit_price text, p_stop_loss_price text) RETURNS jsonb`. Same body as the 0022 version except:
    - exactly one of amount / quantity / `p_size_pct` (1–100) is given;
    - `p_size_pct` resolves via `internal.size_for_pct` **after** the position and Cash locks, before the reserve check;
    - exit prices allowed only on `buy`/`short` (else `invalid_order`), parsed with `parse_decimal(…, 8)`, checked with `check_exits(side='buy', coalesce(limit, stop, last_price), tp, sl)`, stored in `entry_take_profit` / `entry_stop_loss`;
    - `verify_pin` call replaced by `internal.trade_auth(me, p_pin, p_unlock_token)`;
    - fingerprint includes size_pct, tp, sl.
  - `internal.size_for_pct(me memberships, i instruments, pos positions, p_side order_side, p_type order_type, p_limit numeric, p_ref numeric, p_pct integer) RETURNS TABLE (amount_cents bigint, quantity numeric)`:
    - room = `least(buying_power_cents(me.id), cap_cents(me) - invested_cents(me.id))` × pct / 100, floored;
    - `buy` + fractionable → `amount_cents = room` (fail `below_minimum` if < 100);
    - `buy` not fractionable → largest whole `q` with `reserve_for('buy', type, NULL, q, limit, ref) <= room`;
    - `short` → largest whole `q` with `reserve_for('short', …) <= room`;
    - `sell` → `avail = pos.quantity - pending_close_qty(...)`; `q = trunc(avail * pct / 100, 8)` (whole if not fractionable; exactly `avail` at 100);
    - `cover` → `floor((abs(pos.quantity) - pending covers) * pct / 100)`;
    - `q <= 0` → `insufficient_funds` (buy/short) or `insufficient_position` (sell/cover).
  - `api.modify_order(p_family_id uuid, p_order_id uuid, p_limit_price text, p_stop_price text, p_take_profit_price text, p_stop_loss_price text, p_unlock_token text, p_pin text) RETURNS jsonb` — full-state update (client always sends all four; null exit = none). Own open order, `exit_role IS NULL`, type limit/stop (`order_not_modifiable`); the price matching the type is required; frozen → `wallet_frozen`; trading disabled and side in (buy, short) → `trading_disabled`; exits only on buy/short, checked against the new entry price; new reserve via `reserve_for`; `new - old > buying_power` → `insufficient_funds`; `check_investing_cap(me, new - old)` when positive; `trade_auth`; `UPDATE … armed_at = now()`; `orders_signal(o,'modified')`; returns `{ok, order}`.
  - `api.set_position_exits(p_family_id uuid, p_symbol text, p_take_profit_price text, p_stop_loss_price text, p_unlock_token text, p_pin text) RETURNS jsonb` — kid only; needs a position (`insufficient_position`); both null → just cancel exits (allowed while frozen); otherwise frozen → `wallet_frozen`; `check_exits(pos.quantity > 0, last_price, tp, sl)`; `trade_auth`; locks exit orders then the position; `set_exits`; returns `{ok, exits}`.
  - `internal.order_json` adds `exit_role`, `oco_group`, `take_profit_price`, `stop_loss_price` (entry exits, via `dec`).
  - `internal.position_json` adds `exits: {take_profit: {order_id, price}|null, stop_loss: {order_id, price}|null}`.
  - `api.instrument` adds `max: {buy: {amount_cents|quantity}, sell: {quantity}, short: {quantity}, cover: {quantity}}` from `size_for_pct(…, 100)` at market, each `null` when it fails (wrap each in `BEGIN … EXCEPTION WHEN raise_exception THEN NULL`). Note: `api.instrument` is `STABLE`; `size_for_pct` must not take locks there (pass the row already read).
  - RPC: `place_order` adds `'unlock_token','size_pct','take_profit_price','stop_loss_price'`; `modify_order: ['family_id','order_id','limit_price','stop_price','take_profit_price','stop_loss_price','unlock_token','pin']`; `set_position_exits: ['family_id','symbol','take_profit_price','stop_loss_price','unlock_token','pin']`.
  - Error copy: `invalid_exit: 'Auto-sell has to be above the price and the loss limit below it (the other way round for a short).'`, `order_not_modifiable: "That order can't be changed."`.

- [ ] **Step 1:** Write the migration. `CREATE OR REPLACE` the reads from their latest definitions (grep `FUNCTION internal.order_json`, `internal.position_json`, `api.instrument` across migrations; take the last one).
- [ ] **Step 2:** Update `rpc.js` and `errors.js`.
- [ ] **Step 3:** `npm run db:migrate`. Expected: `applied 0031_trading_order_api.sql`.
- [ ] **Step 4:** Commit `feat(db): exits on orders, modify_order, set_position_exits and server-sized Max`.

---

## Phase 2 — Ticket

### Task 4: Unlock on the client

**Files:**
- Create: `web/src/pages/invest/TradeAuth.jsx`
- Modify: `web/src/pages/invest/InvestPage.jsx` (wrap `KidInvest` content in `<TradeAuthProvider familyId>`)

**Interfaces:**
- Produces: `TradeAuthProvider({familyId, children})`; `useTradeAuth() → { expiresAt: number|null, withAuth(call: (auth:{unlock_token}) => Promise<any>, opts?: {title, subtitle}) => Promise<any|null>, lock(): Promise<void> }`.
  - `withAuth`: valid token → `call({unlock_token})`; error code `unlock_expired` → clear token and continue; no token → `askPin` (from `PinProvider`) with `pin => rpc('unlock_trading', …)` then store token/expiry and return `call(...)`. Resolves `null` if the PIN pad is cancelled.
  - Token auto-clears at `expiresAt` (timer). `lock()` calls `lock_trading` and clears.

- [ ] **Step 1:** Implement the provider and hook.
- [ ] **Step 2:** `cd web && npm run lint`. Expected: no errors.
- [ ] **Step 3:** Commit `feat(web): 15-minute trading unlock`.

### Task 5: Trade plan store

**Files:**
- Create: `web/src/pages/invest/tradePlan.js`

**Interfaces:**
- Produces: `usePlan(symbol) → plan|null`, `setPlan(symbol, patch | null)`, `getPlan(symbol)`. `plan = { side: 'buy'|'short', entry: string|null /* null = market */, tp: string|null, sl: string|null, qty: string|null /* estimated, for labels */ }`. Module-level `Map` + listeners, read with `useSyncExternalStore`. Exported so the ticket (writer) and chart overlay (reader/writer on drag) share it.

- [ ] **Step 1:** Implement. **Step 2:** lint. **Step 3:** Commit `feat(web): shared trade plan between ticket and chart` (may be folded into Task 6's commit).

### Task 6: New order ticket

**Files:**
- Create: `web/src/pages/invest/ticket/OrderTicket.jsx` (layout and submit), `ticket/SizeField.jsx` (amount/shares input, Max, 25/50/75/100% chips), `ticket/ExitFields.jsx` (Auto-sell / Loss limit rows, price ⇄ % input, existing-exits view on Sell/Cover), `ticket/FilledCard.jsx`, `ticket/useTicket.js` (form state, side rules, estimates, request body)
- Delete: `web/src/pages/invest/OrderPanel.jsx` after moving its side rules and labels into `useTicket.js`
- Modify: `InvestPage.jsx`, `MobileInvest.jsx` (import `OrderTicket` in place of `OrderPanel`, same props)
- Modify: `web/src/lib/errors.js` if new copy is needed

**Interfaces:**
- Consumes: `useTradeAuth().withAuth` (Task 4), `setPlan/usePlan` (Task 5), `instrument.max`, `position.exits`, `order_json` fields (Task 3).
- Produces: `OrderTicket({familyId, symbol, portfolio, onPlaced})` (same props as old `OrderPanel`).

Behaviour (spec "Ticket"): one screen, no Review; trade button labelled `"{Side} {SYMBOL} {size}"` in gain colour for Buy/Cover, loss colour for Sell/Short, Enter submits. Max/% chips send `size_pct` (100/25/50/75) instead of amount/quantity, while showing `instrument.max` as a preview. Exit rows only on Buy/Short; `%` converted to a price against the entry (limit/stop or live price) at submit. When the position already has exits and the new order carries exits, show `This replaces your current loss limit $X / auto-sell $Y.` above the button. Lock chip top-right shows `mm:ss` left and "Lock now". For stocks, the exit rows note "Triggers while the market is open." `FilledCard` shows the last placed order live from realtime (`version`): Working (with cancel) → `Filled · Bought 1.077 AAPL at $232.10 · $250.00` + exits line `Auto-sell $260 · Loss limit $215 · watching`; also a desk-corner toast when the ticket is not on screen (mobile sheet closed). While a Buy/Short has an exit toggled on, the ticket writes the plan with `setPlan`; it clears the plan on symbol change, side change to Sell/Cover, or after placing.

- [ ] **Step 1:** Implement the files. Keep each under ~200 lines.
- [ ] **Step 2:** `cd web && npm run lint && npm run build`. Expected: both pass.
- [ ] **Step 3:** Commit `feat(web): one-click order ticket with Max, exits and filled card`.

---

## Phase 3 — Chart trading

### Task 7: Position box renderer and trade overlay

**Files:**
- Create: `web/src/pages/invest/chart/trading/positionBox.js` — `drawPositionBox(ctx, {x1, x2, yEntry, yTarget, yStop, long}, labels: {target, stop, center})` and `hitPositionBox(geom, x, y, tol) → 'entry'|'target'|'stop'|'right'|'body'|null`. Green zone `#34d399` at 0.15 alpha, red `#f87171` at 0.15, label pills matching the owner's screenshot (Target / Stop pills with price, %, $ P&L, amount; centre pill with Qty, Open P&L, Risk/reward).
- Create: `web/src/pages/invest/chart/trading/TradeOverlay.js` — class `TradeOverlay({chart, series, container, onPlanDrag, onExitsDrop, onOrderDrop, onOrderCancel, onExitRemove})`, an `ISeriesPrimitive` like `DrawingsPrimitive` in `drawings/tools.js`, with `setState({plan, live, orders, lastPrice})` and `destroy()`.
  - `plan` → draft box (handles: target, stop, and entry only when `plan.entry !== null`); drag calls `onPlanDrag(patch)` on every move (updates ticket live).
  - `live = {long, qty, avgPrice, tp, sl, tpOrderId, slOrderId}` → live box anchored at the position; dragging target/stop moves locally and calls `onExitsDrop({tp, sl})` **only on pointerup**; × on a line → `onExitRemove(role)`.
  - `orders` (open non-exit limit/stop) → order lines with pill `"{Side} {qty} @ {price}  ×"`; drop → `onOrderDrop(order, price)`, × → `onOrderCancel(order)`.
  - Pointer handling registers on the container in the capture phase and `stopPropagation()` when it hits, so `DrawingManager` doesn't also start a drag.
  - Price-axis labels for each line via `series.createPriceLine` (recreated on state change).
- Modify: `web/src/pages/invest/chart/ChartPanel.jsx` — new optional prop `trade` (`{plan, live, orders, onPlanDrag, onExitsDrop, onOrderDrop, onOrderCancel, onExitRemove}`); creates/destroys the overlay with the chart; calls `setState` when `trade`, bars or live price change.

- [ ] **Step 1:** Implement renderer, overlay and ChartPanel wiring.
- [ ] **Step 2:** lint + build.
- [ ] **Step 3:** Commit `feat(web): position box and draggable order lines on the chart`.

### Task 8: Connect chart trading to the desk

**Files:**
- Create: `web/src/pages/invest/useChartTrade.js` — `useChartTrade({familyId, symbol, portfolio, openOrders, reload}) → trade` (the ChartPanel `trade` prop). Reads `usePlan(symbol)`; `live` from `portfolio.positions` + `position.exits`; `orders` from `openOrders` filtered to the symbol and `exit_role == null`. Callbacks: `onPlanDrag` → `setPlan`; `onExitsDrop` → `withAuth(a => rpc('set_position_exits', {...}))`; `onOrderDrop` → `withAuth(a => rpc('modify_order', {…full state…}))` (pending entries with exits are drawn as a draft box from the order's `take_profit_price`/`stop_loss_price`, and dragging them also calls `modify_order`); `onOrderCancel` → `rpc('cancel_order')`; `onExitRemove(role)` → `set_position_exits` with that side null. On error or cancelled PIN: show the error with `ErrorText` and `reload()` so lines snap back.
- Modify: `DeskLayout.jsx` (pass `trade` per panel), `InvestPage.jsx` (build it per panel symbol), `MobileInvest.jsx` (pass `trade` with drag callbacks omitted → overlay read-only).

- [ ] **Step 1:** Implement. **Step 2:** lint + build. **Step 3:** Commit `feat(web): drag exits and orders on the chart`.

---

## Phase 4 — Chart tools and polish

### Task 9: Drawing model — style, multi-point, history

**Files:**
- Modify: `web/src/pages/invest/chart/drawings/tools.js`

**Interfaces:**
- Shape module contract grows: `{type, label, points: number|'multi'|'free', draw(ctx, pts, style, view), hit(pts, x, y, tol, view), defaults?: style}`; `view = {width, height, toY(price), toPrice(y)}` for shapes that need axis math (fib, measures, positions).
- Drawing record: `{id, type, points, style: {color, width, dash: 'solid'|'dashed'|'dotted', fill, opacity, text, locked}}`; missing `style` → `{...shape.defaults, color: '#7b9bff', width: 1.5, dash: 'solid'}`.
- `DrawingManager` gains: `setStyle(id, patch)`, `selected()` → drawing|null, `selectionAnchor()` → `{x, y}` for the style bar, `undo()`, `redo()` (snapshot stacks, max 100, pushed on every `changed()`), `setHidden(bool)`, `setLockedAll(bool)`, `deleteAll()` (undoable), `'multi'` placement (click adds points, double-click/Enter finishes), `'free'` placement (pointer drag, points simplified with Ramer–Douglas–Peucker at 1.5 px, capped at 200), keyboard: ⌘/Ctrl+Z, ⇧⌘Z/Ctrl+Y, Esc, Delete/Backspace, Alt+T trend, Alt+H horizontal line, Alt+F fib retracement.
- `onChange(drawings)` callback unchanged, so ChartPanel's save path keeps working.

- [ ] **Step 1:** Implement, keeping the 5 existing shapes working against the new contract.
- [ ] **Step 2:** lint + build. **Step 3:** Commit `feat(web): drawing styles, undo/redo and multi-point tools`.

### Task 10: New drawing tools

**Files (each a shape module in `web/src/pages/invest/chart/drawings/`):**
- `ExtendedLine.js` (2 pts, both directions), `HorizontalRay.js` (1 pt, to the right), `VerticalLine.js` (1 pt), `ParallelChannel.js` (3 pts), `FibExtension.js` (3 pts; levels 0, 0.618, 1, 1.618, 2.618), `Ellipse.js` (2 pts, bounding box), `Path.js` (`'multi'`), `Brush.js` (`'free'`), `Text.js` (1 pt, `style.text`), `Callout.js` (2 pts, bubble + pointer, `style.text`), `Arrow.js` (2 pts), `PriceRange.js` (2 pts; label `Δ$` and `Δ%`), `DateRange.js` (2 pts; label bars and duration), `LongPosition.js` / `ShortPosition.js` (3 pts: entry, target, stop; right edge from entry time + 20 bars default; render with `positionBox.drawPositionBox`, no orders).
- Modify: `tools.js` `SHAPES` registry.

- [ ] **Step 1:** Implement the modules and register them.
- [ ] **Step 2:** lint + build. **Step 3:** Commit `feat(web): TradingView-style drawing toolset`.

### Task 11: Toolbar, style bar and finish

**Files:**
- Modify: `web/src/pages/invest/chart/DrawingToolbar.jsx` — groups with flyouts (Cursor · Lines · Fibonacci · Shapes · Annotation · Measure · Positions), each remembering its last tool in `localStorage` (`kinomy:tool-group:<group>`); then Magnet, Lock all, Hide all, Delete all (undoable), Undo, Redo. lucide icons; tooltips with shortcut hints.
- Create: `web/src/pages/invest/chart/StyleBar.jsx` — floating over the chart at `selectionAnchor()`: colour swatches (8 from the chart palette), width 1/2/3/4, dash style, fill opacity (shapes), text input (text/callout), lock, delete.
- Modify: `ChartPanel.jsx` — wire toolbar/style bar to the manager; crisp lines at device pixel ratio; selected-drawing price labels on the axis; hover/drag cursor states.
- Modify: ticket/overlay CSS as needed for motion (FilledCard slide-in, button press states), respecting `prefers-reduced-motion`.

- [ ] **Step 1:** Implement (use the frontend-design skill for the visual pass).
- [ ] **Step 2:** `cd web && npm run lint && npm run build`. Expected: both pass.
- [ ] **Step 3:** Commit `feat(web): grouped chart toolbar, style bar and visual polish`.
