# kinomy Project 3: Trading (stocks + crypto) — design

Status: draft for approval, 2026-12-03. Extends [kinomy-design.md §7.2–7.3](../../kinomy-design.md). Calls marked
**(my call)** were made by the designer and can be overruled; everything else was decided with the owner.

## 1. What this is and why

Kids have earned, sent, saved and spent. Project 3 lets them **invest**: buy real stocks, ETFs and crypto at real
prices with their kinomy money, short stocks, and **lose money** when they're wrong. The point is the lesson, so it
has to feel like Robinhood on the phone and Robinhood Legend on the web, and the numbers have to be right.

Success: a teen can find a stock they know, buy $5 of it in a few taps, watch it move, sell it, and see the
gain or loss land in their Cash. Parents can turn trading or shorting off and cap how much goes in.

## 2. Goals, non-goals, anti-goals

**Goals**
- **Stocks and ETFs:** any US-listed stock or ETF, found by search (owner decision). Fractional shares; market,
  limit and stop orders; long and short (150% coverage, automatic buy-back at 120%).
- **Crypto:** real coins at live prices, 24/7, fractional, long and short (short added 2026-12-06, see decisions.md), hold only. Same three order types **(my call)**.
- Parent controls per kid: trading on/off, shorting on/off, investing cap.
- Family leaderboard by portfolio return.
- iPhone: Robinhood-style Invest tab. Web: Legend-style trading desk with multiple charts, indicators and drawing
  tools.

**Non-goals (this project)**
- Options, futures, leverage on longs, dividends, borrow fees, extended-hours trading, crypto transfers.
- A licensed market-data feed. That comes before **other** families get stocks (§3).
- Android. It gets this later from the API, through a Project 3 addendum to `docs/android-handoff.md`.
- Parents trading. With ∞ money it means nothing; they view kids' portfolios **(my call)**.

**Anti-goals (failure even if it works)**
- Money moving anywhere but inside a Postgres `api.*` / `service.*` function.
- A kid's Cash going below zero, from a fill, a short loss, rounding, or a race between two fills.
- A kid profiting from stale prices (trading on a price they know is old).
- A fill happening twice, or a canceled order filling.
- Showing stock prices to families outside the owner's own before the data is licensed for it.

## 3. Constraints and things we found

- **Business model: free for now; the owner's family first** (owner decision). Free stock-data plans are generally
  licensed for personal use and not for display to other users. So:
  - **Data terms (owner decision):** the owner accepts using Alpaca's free data for their own family at their own
    discretion; a licensed feed comes before any other family gets stocks.
  - **Stocks:** Alpaca's free market data (IEX feed: live trades and quotes, historical bars, a WebSocket stream
    limited to about **30 symbols**, REST lookups for everything else) **(my call)**. Requires a free Alpaca account;
    the builder must read Alpaca's data terms before going live.
  - **Crypto:** Coinbase Exchange public WebSocket and REST (no key, no symbol limit to speak of) **(my call)**.
  - Stocks are switched on **per family** by a server-side flag (`families.stocks_enabled`, default false, set by
    the operator with SQL, not from any app). Other families see crypto only until a licensed feed exists.
- **The price source must be swappable.** A later licensed feed may be 15-minute delayed. The fill rule (§5.4)
  works the same with any lag, so switching vendors doesn't change trading rules.
- The ledger is immutable, double-entry, integer cents, kid accounts can't go negative, the treasury can
  (`db/migrations/0002_ledger.sql`). The `investing` account type already exists; kids don't have one yet.
- Every money function follows the `0004_payments.sql` pattern: who → validate → PIN (wrong PIN returned, not
  raised) → idempotency → lock, check, post, notify.
- pg_cron runs `internal.run_jobs()` every 15 minutes and can't reach the internet, so it can't stream prices or
  fill orders promptly.
- Realtime today sends small `{type, id, family_id}` events over `/realtime`; prices are a new, much busier stream.
- The web desk charts with **TradingView Lightweight Charts** (owner decision); we write indicators, drawing tools,
  layouts and styling ourselves.

## 4. Approaches considered

1. **Money logic in Postgres, a Node market service feeds prices (chosen by the owner).** A Node process streams
   prices from Alpaca and Coinbase into Postgres and, as prices move, calls `service.*` functions that fill orders
   and run margin checks. Placing, canceling, filling and buy-backs are database functions like every other money
   action, so the ledger guarantees, idempotency, row locks and RLS stay in one place.
2. **Fill logic in Node, inside database transactions.** Easier to write in JS, but money rules would live in two
   places, against the project's rule that money only moves inside Postgres. Rejected.
3. **Fill orders from pg_cron.** Too slow (seconds at best) and pg_cron can't reach the price feeds. Rejected.

## 5. The design

### 5.1 Instruments and prices

- `instruments`: symbol, name, kind `stock | etf | crypto`, exchange, fractionable, tradable, status. Stocks/ETFs
  synced daily from Alpaca's asset list; crypto from Coinbase's USD products that are online. Search by symbol and
  name prefix.
- **Live stream slots (owner decision).** The ~30 Alpaca slots go, in order, to: symbols with open orders, then held
  positions (long or short) across all families with stocks on, then watchlists, then a fixed **popular list**
  (AAPL, TSLA, NVDA, MSFT, AMZN, GOOGL, META, SPY, QQQ, …) to fill what's left. Recomputed when any of those change.
  Crypto: stream everything held, watched or ordered, plus the top ~20 coins **(my call)**.
- **Anything else:** opening a symbol fetches its latest trade by REST and polls about every 5 s while someone is
  viewing it **(my call)**. An order on an unstreamed symbol pulls it into the stream until it fills or is canceled.
- Stored in Postgres: `quotes` (latest price, timestamp, previous close, day change) and `ticks` (recent trades for
  streamed symbols, kept ~1 hour, used to price fills at a moment in time) **(my call)**.
- **Market clock:** Alpaca's clock/calendar (holidays, early closes). Regular hours only for stocks.
- **Prices to apps:** clients subscribe to symbols over the existing `/realtime` socket (a `subscribe`/`unsubscribe`
  message) and receive price ticks throttled to ~1 per second per symbol **(my call)**. Stock ticks go only to
  members of families with `stocks_enabled`.
- **Chart history:** `GET /api/market/bars?symbol&range=1D|1W|1M|3M|1Y|5Y|ALL` proxies Alpaca bars / Coinbase
  candles, cached (1D for ~1 minute, longer ranges for ~1 hour) **(my call)**.

### 5.2 Accounts and money flow

- Each kid membership gets an **Investing** account (migration backfills existing kids). Its cents balance =
  **cost basis of long positions + short margin**. Positions (quantities) live in a `positions` table, not in
  the ledger.
- **Buy** (long): Cash → Investing, the cost. **Sell:** Investing → Cash, the cost basis of what was sold; the gain
  comes from the treasury to Cash (or the loss goes from Investing to the treasury). So the treasury's "printed"
  total includes everyone's realized trading gains and losses.
- **Kids trade straight from Cash** (no transfer step), like Robinhood **(my call)**.
- **Rounding (my call):** a buy's cost rounds **up** to the cent, a sale's proceeds round **down**, so a kid can't
  farm rounding.
- New `txn_kind`s: `trade_buy`, `trade_sell`, `short_open`, `short_cover`, `margin_call`, `position_closeout`
  (names are the builder's).
- Quantities are `numeric(28,8)`; prices `numeric(20,8)` in dollars per unit; cents stay `bigint`.

### 5.3 Orders

- Sides: **buy**, **sell** (longs), **short**, **cover** (stocks only for short/cover).
- Size: in **dollars** (fractional) or **quantity**. Minimum $1 for dollar orders **(my call)**. Shorts are whole
  shares only **(my call: keeps margin math and buy-backs simple)**.
- Types: **market**, **limit**, **stop** (stop becomes a market order when the price crosses it).
- Time in force: market orders until filled (or the next open); limit and stop orders **good till canceled, up to
  30 days** **(my call)**.
- Placing an order needs the kid's **PIN** (design §6) and an idempotency key. Cancel needs no PIN.
- **Buying power:** `available = Cash − reservations of open buy/short orders`. A buy reserves its limit (or last
  price + 5% for market/stop) × size; a short reserves its 50% margin. Reservations are bookkeeping, not ledger
  moves **(my call)**. If Cash fell short by fill time (e.g. spent at the store), the order is canceled
  `insufficient_funds` and the kid is notified.
- Sell/cover can't exceed the position (no accidental short from a sell).
- Placing checks: trading on, family stocks flag (for stocks), shorting on (for short), tradable/fractionable, wallet
  not frozen, investing cap (§5.6).

### 5.4 Fills (the fair-fill rule)

- **Market order:** fills at the **last trade at or before the moment it was placed**, once the feed has passed that
  moment. With Alpaca's live feed that's a second or two; with a delayed feed it would be ~15 minutes and the apps
  show "Filling…". Placed while the market is closed: fills at the **first trade after the open**.
- **Stale last trade (my call):** IEX carries only a few percent of US volume, so a thinly traded stock's last IEX
  trade can be minutes old. If the last trade before placement is more than **15 seconds** old (measured in feed
  time), the order instead fills at the **first trade after it was placed**. A kid can never buy at a price they
  know is old.
- **Tradable universe (my call):** only stocks and ETFs listed on NYSE, Nasdaq, NYSE Arca, Cboe BZX and NYSE
  American; no OTC / pink sheets. **Leveraged and inverse ETFs (TQQQ, SQQQ, …) are allowed** (owner decision).
- **Limit:** fills when a trade crosses the limit, at the limit or better. **Stop:** when a trade crosses the stop,
  fills at that trade's price **(my call)**.
- No partial fills **(my call)**.
- The market service calls `service.fill_order(order_id, price, price_time)`; the function locks the order and the
  kid's accounts, re-checks the order is still open, posts the ledger, updates the position, and is safe to call
  twice. Kid and parents get a notification ("Bought $5.00 of AAPL at $231.40").

### 5.5 Shorts and margin calls (owner decision: real-broker style)

- Shorting $100 of stock: the **$100 of sale proceeds is held** (never credited to Cash) and the kid adds **$50 of
  their own Cash as margin**, so the position is covered **150%**. In the ledger only the kid's margin moves
  (Cash → Investing); the proceeds are tracked on the position as its entry value.
- **Coverage ratio** = (entry value + margin) / current value. At open it's 150%.
- When it falls below **120%**, i.e. the stock has risen about **25%**, the market service triggers
  `service.margin_call`: the position is bought back at the current price, the loss is taken from the margin, the rest
  returns to Cash, and the kid and parents are notified.
- The kid can only lose more than their margin if the price gaps up **50%+** past the trigger (overnight, halt).
  Then the kid ends at zero for that position and the **treasury absorbs the rest**. The kid never goes negative.
- Checked on every tick for shorted symbols (they always get a stream slot) and at the open after weekends and
  holidays.
- Cover: margin back to Cash; a gain comes from the treasury, a loss goes from the margin to the treasury.

### 5.6 Parent controls (per kid)

- **Trading** on/off (default **on**), **Shorting** on/off (default **off**), **Investing cap** as a % of the kid's
  total money (Cash + Savings + Investing at market value), default **50%** **(my calls)**.
- The cap counts long market value + short margin + open-order reservations. An order that would cross it is
  refused `over_investing_cap`. Prices moving later don't force selling.
- Turning trading off blocks new buys/shorts; the kid can still sell and cover. Open buy orders are canceled.
- Freezing a wallet blocks all new orders; fills of already-open orders and margin calls still happen.
- Parents see each kid's portfolio, orders and trades.

### 5.7 Corporate actions and odd cases

- **Splits:** a daily job reads Alpaca corporate actions for held and ordered symbols and applies the ratio to
  positions (short margin is unchanged), and open limit/stop prices and quantities are adjusted. Kids are notified.
- **Delisting / symbol no longer tradable:** positions are closed at the last price (`position_closeout`) and
  open orders canceled **(my call)**.
- **Removing a kid:** open orders are canceled and positions closed at the last price before the existing sweep
  to the treasury.
- A family whose `stocks_enabled` is turned off keeps its positions (sell-only) **(my call)**.

### 5.8 Leaderboard and portfolio history

- A snapshot of each kid's portfolio value (long value + short margin ± short P&L) every 5 minutes while anything they
  hold trades, and a daily close snapshot **(my call)**. These power the portfolio chart (1D/1W/1M/1Y/All).
- **Leaderboard:** siblings ranked by **time-weighted return** over Week / Month / All time, so a kid who invested
  more doesn't rank higher just for that **(my call)**. Kids with no trades are listed as "not investing yet".

### 5.9 Where it shows up

| | Kid | Parent |
|---|---|---|
| iPhone | **Invest** tab: portfolio value + chart, buying power, holdings, watchlist, search, stock/coin page (big chart, 1D/1W/1M/1Y/All, stats, position), order ticket (dollars/shares, type, review, PIN), orders, leaderboard | Kid detail → Investing: controls, portfolio, orders |
| Web | **Trading desk** (`/invest`): 1/2/4-chart layouts, indicators (SMA/EMA, RSI, MACD, volume), drawing tools (trend line, horizontal line, ray, rectangle, Fib retracement), watchlists, order panel, positions/orders/history tables, leaderboard; plus a simple mobile-width view | The same controls and portfolio view |
| Android | later | later |

- Mobile charts: **Swift Charts** on iPhone **(my call)**, green/red by day change, scrub to see a price.
- Web: Lightweight Charts for candles/axes/zoom; indicators computed in our code; drawing tools through its
  primitives/plugin API, saved per user per symbol on the server **(my call)**; desk layout saved per user.
- Dark Cobalt look throughout; gains/losses use green/red tokens added to the theme.
- Activity feed shows trades ("Bought AAPL · $5.00"), margin calls and close-outs.

### 5.10 The market service

- A separate Node process in `server/` (`npm run market`) **(my call: an API restart doesn't drop streams)**.
  Takes a Postgres advisory lock so only one copy runs.
- Jobs: Alpaca and Coinbase streams with reconnect and backoff; write `quotes`/`ticks`; on each trade, find orders
  and shorts on that symbol that the price triggers and call the `service.*` function for each; fill market orders
  as the feed passes their placement time; open/close handling (fill queued market orders at the open, expire
  orders at 30 days); slot recomputation (§5.1); daily instrument sync and splits; portfolio snapshots.
- Listens on `LISTEN` for order placed/canceled so new orders are picked up within a second.
- **If a feed is down,** nothing fills on stale prices: orders wait, and the apps show "Prices delayed" when the
  last tick is older than ~1 minute during market hours.

### 5.11 Data model (sketch; the builder owns details)

- `families.stocks_enabled`; kid trading settings (trading, shorting, cap %) on the membership or a settings table.
- `instruments`, `quotes`, `ticks`, `watchlists` (per kid, ordered), `orders` (kid, instrument, side, type,
  dollars|quantity, limit/stop, status `open|filled|canceled|expired`, reservation, placed_at, filled price/qty/at,
  cancel reason, transaction id), `positions` (kid, instrument, quantity signed, cost basis cents, margin
  cents), `portfolio_snapshots`, `chart_drawings`, `desk_layouts`, `splits_applied`.
- RLS: a kid sees their own orders, positions and snapshots and the family leaderboard; parents see all kids in the
  family; market tables are readable by members (stock rows only where `stocks_enabled`).
- `api.*`: `market_search`, `instrument` (detail + quote), `place_order`, `cancel_order`, `orders`, `portfolio`,
  `portfolio_history`, `watchlist` / `set_watchlist`, `leaderboard`, `set_trading_controls` (parent),
  `kid_portfolio` (parent), drawings/layout save/load. `home` gains an `investing` summary for kids (additive).
- `service.*` (market service only): `fill_order`, `margin_call`, `expire_orders`, `apply_split`,
  `close_out_instrument`, `record_snapshots`, quote/tick writes.

## 6. Build order

1. **DB (with pgTAP tests):** kinds and investing accounts, market tables, order placing/canceling, fills, shorts and margin calls,
   splits/close-outs, controls, leaderboard and history reads.
2. **Market service:** feeds, quotes/ticks, fills, margin checks, clock, instrument sync, snapshots.
3. **Server:** RPC whitelist, `/api/market/bars`, price subscriptions on `/realtime`.
4. **Web:** parent controls and kid portfolio view; the trading desk (charts, indicators, drawing tools, order
   panel, tables, leaderboard).
5. **iOS:** Invest tab, stock/coin page, order ticket, leaderboard, parent controls. Built and run on the owner's
   Mac.
6. **Docs:** `decisions.md` entry, README API notes, Android handoff addendum.

## 7. Left to the builder

- Table/column names, indexes, function signatures and error codes beyond those named here.
- Feed client details (Alpaca SDK vs. raw WebSocket), reconnect strategy, tick retention.
- The exact popular list and top-coin list.
- Indicator parameters and drawing-tool interactions, within the list in §5.9.
- Visual design within Cobalt.

## 8. Notes

- **Ledger tests: yes** (owner decision, an exception to the standing no-tests rule). pgTAP tests, run with
  `npm run test:db`, are written alongside each money function in build step 1: placing and reserving, fills
  (market, limit, stop, stale-trade rule), rounding, idempotency and double fills, two fills racing for the same
  Cash, shorts and margin calls (including a gap past the margin), splits, close-outs and the investing cap. No app
  or UI tests.
- Before another family gets stocks: pick a licensed vendor (delayed is fine; the fill rule already handles it) and
  decide the business model.
- Commits are semantic (`feat(db): …`, `feat(market): …`, `feat(web): …`, `feat(ios): …`) and made as work progresses.
