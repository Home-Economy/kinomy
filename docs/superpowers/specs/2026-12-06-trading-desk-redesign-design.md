# Trading desk redesign: fast ticket, exits, chart trading, TradingView-level tools

Date: 2026-12-06. Builds on `2026-12-03-trading-design.md`.

## Why

The kid trading desk works, but placing a trade is slow (side → size → type →
Review → PIN, every time) and there is no way to protect or take a profit on a
position without placing separate orders by hand. The owner wants the desk to
feel like Coinbase Advanced / TradingView: trade in one click, Max buttons, a
clear "order filled" moment, auto-sell and loss limits set with the trade and
dragged on the chart, and a chart toolset on par with TradingView that looks
excellent.

## Goals

- One-click trading from the ticket: no Review step, no PIN per trade.
- Max and 25/50/75/100% sizing that the server always accepts.
- Auto-sell (take-profit) and Loss limit (stop-loss) attached to a buy or short,
  one-cancels-the-other, living on the server.
- A TradingView-style Long/Short Position box on the chart, linked two-way with
  the ticket before the trade and with the real exit orders after it.
- Open orders shown as lines on the chart that can be dragged to a new price.
- A TradingView-level drawing toolset with a polished look.

## Non-goals

- iOS and Android apps. They keep working unchanged (the `pin` argument stays).
- New order kinds beyond exits: no trailing stops, no time-in-force choices.
- Real brokerage. Fills stay simulated in Postgres as today.
- Parent-side changes, beyond parents' existing cancel power applying to exits.

## Anti-goals (failure even if it "works")

- An exit order that silently disappears (expires, gets orphaned, or is left
  behind after its position closed) while the kid thinks they are protected.
- A Max that the server then rejects.
- Dragging that places or changes orders mid-drag.
- Losing anyone's existing saved drawings.
- Weakening parent controls: trading off, shorting off, frozen wallet and
  investing cap must still bind every path, including the unlock.

## Decisions made with the owner

- Review screen removed; the live estimate sits on the ticket.
- PIN: one PIN unlocks trading for 15 minutes; no PIN per trade or per drag.
- Exits are set along with the entry and can be dragged on the chart after the
  fill (broker-style), which needs a server "modify".
- Chart tools: extend the existing drawing system (`web/src/pages/invest/chart/drawings/`),
  not TradingView's library (licence-gated, trading features paid) or KLineChart
  (would replace the chart and its saved drawings).
- Tool list (below) agreed.
- Build order: 1 order engine → 2 ticket + unlock → 3 position tool → 4 chart tools/polish.

## Approaches considered

**Exits.** (a) Server-side linked exits, OCO in Postgres — picked. (b) The client
places a limit sell and a stop sell after the fill — rejected: exits vanish if
the app is closed when the entry fills, and the server already refuses a second
full-size sell because open sells may not add up to more than the position
(`internal.pending_close_qty`).

**Unlock.** (a) A short-lived server-issued unlock token accepted in place of the
PIN — picked. (b) The client keeps the PIN in memory for 15 minutes and resends
it — rejected: the PIN lives in page memory and every call still runs bcrypt.

**Chart tools.** As above: extend the existing primitive-based system.

---

## Phase 1 — Order engine: exits and modify

All in new migrations after `0028`. Enum additions go in their own migration
file (see `0019`).

### Exits belong to a position

A position has at most one exit pair: a take-profit and/or a stop-loss, both
closing the **whole** position.

- Long: take-profit = `sell` `limit` at the target; stop-loss = `sell` `stop` at
  the stop price.
- Short: take-profit = `cover` `limit`; stop-loss = `cover` `stop`.
- The two share an `oco_group`; orders gain a nullable `exit_role`
  (`take_profit` | `stop_loss`). Plain orders have neither.
- Exit orders do not expire while their position is open (`expires_at` null).
- Exit quantity always equals the current position size. Any change to the
  position (a manual partial sell/cover, a later buy adding to it) resizes the
  exits in the same transaction; a position that closes by any route (manual,
  the other exit, margin call, closeout) cancels its exits with reason
  `position_closed`.
- When one exit fills, the other is canceled with reason `oco`.
- `pending_close_qty` ignores exit orders (they always track the position).
  Requirement: a kid can always sell or cover manually even when exits exist;
  when the manual order fills, the exits shrink to what is left (or cancel if
  nothing is left).
- Notifications: exit fills say "Auto-sell hit" / "Loss limit hit" with the
  P&L; parents get the existing kid-trade notification.
- Stocks: exits trigger only while the market is open, like stop orders today;
  a gap fills at the next trade. The UI says so.

### API

- `place_order` gains optional `take_profit_price` and `stop_loss_price` (on
  `buy` and `short` only). They are validated at placement and stored on the
  entry order; when the entry fills, `try_fill` sets the position's exits in the
  same transaction. If the entry is canceled, nothing is created.
- `set_position_exits(family_id, symbol, take_profit_price, stop_loss_price, unlock_token|pin)`:
  creates, moves, or removes (null) the position's exits. One call per drag end.
- `modify_order(family_id, order_id, limit_price|stop_price, unlock_token|pin)`:
  changes the price of an open non-exit limit/stop order. Recomputes the
  reserve (buys/shorts) against buying power and the investing cap; on failure
  the order is left unchanged. Signals the market service (`orders_signal`
  action `modified`) so it re-checks at once.
- Validation (both): long target above, stop below the reference price (the
  entry limit/stop if not yet filled, else the last price); mirrored for
  shorts. A stop that is already through the market is rejected, not filled
  instantly.
- `orders` / `portfolio` / `instrument` reads expose `exit_role`, `oco_group`,
  and each position's current exits, so the chart can draw them.
- **Max is sized by the server** *(designer's call)*: `place_order` gains an
  optional `size_pct` (1–100) used instead of amount/quantity. Inside the same
  transaction it resolves to the largest size `reserve_for`,
  `buying_power_cents` and `check_investing_cap` accept for that side, type and
  limit price (whole shares for shorts/covers/non-fractionable; position minus
  what other open orders promise for sell/cover). So Max is always accepted
  even if the price moved. `instrument` also returns indicative max sizes for
  the ticket to display; they're only a preview.

### Exits on an entry that hasn't filled *(designer's call)*

- Exits typed with a % are turned into fixed prices when the order is placed.
- Until the entry fills, its exits live on the entry order. They're edited with
  `modify_order` (which takes optional `take_profit_price` / `stop_loss_price`
  alongside the entry price) and validated against the entry's own price.
  Dragging the entry past its own stop or target is refused.
- `set_position_exits` only works on a filled position.
- The chart draws a pending entry that has exits as a draft box (phase 3) whose
  handles edit that order.

### Exits already crossed at fill time (owner's decision)

If the entry fills at a price that is already past its stop (or target), the
exits are still created. The crossed one fires right away, at the next price,
like a real broker. The kid gets the usual exit-hit notification.

### Adding to a position that has exits (owner's decision)

When an entry with its own exits fills on a position that already has exits,
the new pair **replaces** the old one and covers the whole position. An entry
without exits leaves the existing pair alone, and the pair grows to the new
size. Before the order is placed, the ticket warns: "This replaces your
current loss limit $215 / auto-sell $260." If two pending entries both carry
exits, whichever fills last wins.

### Frozen wallet *(designer's call)*

Existing exits keep firing while a wallet is frozen, so the protection holds.
Creating or moving exits is blocked. Removing one is allowed, the same way
`cancel_order` works today.

### Parent controls

Trading off still allows sells, covers, exits and moving/removing exits (they
reduce risk). Parents can cancel exits like any order. Frozen wallet blocks
everything as today.

## Phase 2 — Ticket and 15-minute unlock

### Unlock

- `unlock_trading(family_id, pin)` → `{ unlock_token, expires_at }`, valid 15
  minutes from PIN entry (fixed, not extended by activity). Kid only. Uses
  `verify_pin`, so the existing 5-tries lockout applies.
- Stored server-side hashed with membership and expiry. `place_order`,
  `modify_order`, `set_position_exits` accept `unlock_token` in place of `pin`;
  `pin` still works (iOS).
- Client keeps the token in memory only; a reload locks again. The ticket shows
  a lock chip with the time left and a "Lock now" action (which revokes the
  token server-side). When locked, the trade button opens the PIN pad, unlocks,
  then places the order in one go.
- `server/src/routes/rpc.js` argument lists updated for every new/changed call.

### Ticket (`OrderPanel.jsx`, rebuilt)

```
┌ AAPL  $232.14  ▲1.2%        🔓 12:40 ┐
│ [ Buy ][ Sell ][ Short ][ Cover ]    │
│ Market | Limit | Stop                │
│ Amount  [$ 250.00        ] [Max]     │
│  25%   50%   75%   100%              │
│ ☑ Auto-sell  [$ 260.00]   +12.0%    │
│ ☑ Loss limit [$ 215.00]    −7.4%    │
│ ≈ 1.077 sh · Buying power $412.50    │
│ [         Buy AAPL  $250          ]  │
└──────────────────────────────────────┘
```

- One screen. The trade button carries the side colour (gain for Buy/Cover,
  loss for Sell/Short) and the summary ("Buy AAPL $250"). Enter places.
- Max and % chips use the server max for the side. Sell/Cover % apply to the
  position (dollars or shares).
- Auto-sell / Loss limit rows show on Buy and Short. Each can be typed as a
  price or a %; the other is shown. Toggling one on draws it on the chart
  (phase 3). On Sell/Cover the ticket shows the position's current exits
  with an edit/remove action instead.
- Side rules stay as today (no Buy while short, Short needs shorting on, etc.).
  Hidden sides stay hidden.
- **Filled card:** on a fill, a card slides in at the top of the ticket (and as
  a toast in the desk corner if the ticket isn't visible): "Filled · Bought
  1.077 AAPL at $232.10 · $250.00", then "Auto-sell $260 · Loss limit $215 ·
  watching". Working limit/stop orders show "Working" with a cancel. Driven by
  the existing realtime order events.
- Mobile web (`MobileInvest.jsx`): same ticket in the existing sheet.

## Phase 3 — Long/Short Position tool on the chart

Modelled on TradingView's Position tool (owner's reference screenshot):
green target zone, red stop zone, entry line between, labels with price, %,
P&L and amount, centre label with quantity, open P&L and risk/reward.

Three kinds of box, one renderer:

1. **Draft** — mirrors the ticket while Auto-sell/Loss limit is on. Handles:
   target, stop, and entry (entry only for limit/stop entries; market entries
   track the live price). Dragging updates the ticket; typing moves the
   handles. Not saved. Placing the order turns it into (3).
2. **Saved drawing** — Long Position / Short Position as plain drawing tools,
   saved with other drawings, no orders attached.
3. **Live** — derived from the position and its exits (not saved as a
   drawing). Live open P&L. Dragging target/stop calls `set_position_exits` on
   drag end only, optimistically, snapping back with an error if refused. An ×
   on each line removes that exit.

Open non-exit limit/stop orders draw as labelled order lines (side, qty, price,
×) that drag → `modify_order` on release, × → `cancel_order`.

Each chart in a 1/2/4 layout shows its own symbol's live lines. On mobile web
live lines are visible; editing there is through the ticket (builder may enable
touch dragging if it falls out naturally).

## Phase 4 — Chart tools and polish

### Tools (agreed)

- Lines: trend line, ray, extended line, horizontal line, horizontal ray,
  vertical line, parallel channel
- Fibonacci: retracement (exists), extension
- Shapes: rectangle (exists), ellipse, path, brush
- Annotation: text, callout, arrow
- Measure: price range, date range
- Positions: Long Position, Short Position (phase 3 renderer)

### Behaviour

- Left toolbar grouped like TradingView: one button per group with a flyout
  showing the group's tools; the group remembers its last-used tool.
- Floating style bar on the selected drawing: colour, line width, line style
  (solid/dashed/dotted), fill/opacity for shapes, text for text tools, lock,
  delete.
- Global: magnet (exists), lock all, hide all, delete all (with undo),
  undo/redo (Ctrl/⌘+Z, ⇧⌘Z) — undo/redo is the designer's addition.
- Keyboard: Esc cancels a tool, Delete removes the selection, a few
  TradingView shortcuts (Alt+T trend, Alt+H horizontal line, Alt+F fib).
- Drawing schema grows a `style` object; drawings saved before this keep
  loading with defaults. Brush paths are simplified so a symbol's drawings
  stay under the 64 KB limit (`server/src/routes/rpc.js`).

### Look

Follow `docs/kinomy-design.md` and the existing dark chart theme in
`ChartPanel.jsx`, raised to TradingView/Coinbase finish: crisp 1px lines at
device pixel ratio, price-axis labels for selected drawings and order lines,
smooth handle hover/drag states, consistent label pills, tasteful motion on the
ticket and filled card. The builder uses the frontend-design skill for this
phase and for the ticket.

## Constraints

- Postgres holds all money logic (`api.*`, `internal.*`, `service.*`); the
  Express RPC layer only whitelists arguments.
- Money in cents, quantities/prices as decimal strings over the API.
- Shorts and covers stay whole shares.
- Owner rule: no tests written or run unless asked; ESLint must pass.
- Commit per meaningful step with semantic messages (feat/fix/chore).

## Left to the builder

- Exact columns/tables (e.g. whether entry exits live on the order row or a
  side table), migration split, and the `pending_close_qty` rule within the
  requirement above.
- Unlock token format and storage.
- Component structure for the ticket and chart overlays, and how the live
  overlay hooks into `DrawingManager`.
- Tool icons, flyout layout, exact copy within the tone of the app.
