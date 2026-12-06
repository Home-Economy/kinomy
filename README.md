# kinomy

A family economy with simulated money. A parent is the family bank. Teens get a wallet, a savings account and an
investing account. They earn money from allowance and chores, spend it in a family store, send it to siblings, save
it for interest set by the family, and invest it at real market prices. None of it is real money. kinomy is not a
bank, broker, payment service or exchange, and nothing in it can be cashed out.

Live at <https://kinomy.jiayangchen.com/>. The web app is at `/app`. The iPhone and Android apps are in this
repository but not in the app stores.

| Public site | Parent home | Teen wallet (phone) |
|---|---|---|
| ![The public site's hero](docs/screenshots/site-hero.png) | ![A parent's home: what needs review, kids and family activity](docs/screenshots/parent-home.png) | ![A teen's wallet on a phone](docs/screenshots/teen-wallet-phone.png) |

Product spec: [docs/kinomy-design.md](docs/kinomy-design.md). Visual design system:
[docs/design-system.md](docs/design-system.md). Changes and calls: [docs/decisions.md](docs/decisions.md).
Screenshots use the made-up Park family from the demo seed below.

There is no license file yet, so the source is public but not open source.

## Layout

| Path | What |
|---|---|
| `db/migrations` | Postgres schema, row-level security, and every money function (`api.*`) |
| `db/tests` | pgTAP tests (each file runs in a rolled-back transaction) |
| `db/tests-node` | Concurrency tests on real parallel connections (Node test runner) |
| `server` | Express API: Clerk auth, RPC to `api.*`, realtime socket, push worker, webhooks, photos |
| `web` | Web app: Vite + React 19 + React Router 7 + Tailwind 4, served by the API on the same origin |
| `ios` | SwiftUI app |
| `android` | Native app (next) |

## Run it locally

```sh
npm install && (cd server && npm install)
npm run db:up         # Postgres 17 + pg_cron + pgTAP in Docker, on 127.0.0.1:54329
npm run db:migrate    # apply db/migrations to the kinomy database
npm run test:db       # fresh kinomy_test database, all pgTAP + concurrency tests

cp server/.env.example server/.env   # add Clerk keys, or set KINOMY_DEV_AUTH=1 for local-only testing
(cd server && npm run dev)           # API on :8787
(cd server && npm run market)        # market service: live prices and order fills (trading)
```

## Deploy

Production runs `docker-compose.prod.yml` (Postgres, migrations, API + web app, market service). See
[deploy/README.md](deploy/README.md).

## How the backend fits together

- **Money only moves inside Postgres.** Each action is one `SECURITY DEFINER` function in the `api` schema. It checks membership and role, the PIN, the idempotency key, balances, the freeze, and the daily limit, then posts a double-entry transaction and writes notifications, all in one database transaction. Clients can only `SELECT` (filtered by RLS) and call `api.*`.
- **Ledger invariants are enforced by the database itself.** Entries are immutable. Every transaction sums to zero (checked at commit). Cached balances change only through entries. Kid balances can't go below zero. Only the treasury may go negative.
- **The API is thin.** It verifies the Clerk session, then per request runs `BEGIN; SET LOCAL ROLE kinomy_user; set_config('request.jwt.claims', {"sub": <clerk id>})` and calls `api.<fn>`. The apps call `POST /api/rpc/<fn>` with the arguments listed in `server/src/routes/rpc.js`.
- **Realtime.** Committed changes `pg_notify` on `kinomy_events`. The API pushes small `{type, id, family_id}` events over `wss://…/realtime` to the right members, and the apps refetch.
- **Jobs.** pg_cron runs `internal.run_jobs()` every 15 minutes. It creates chore occurrences, expires missed chores, pays allowances, accrues interest daily, and pays it monthly. Every step is idempotent.
- **Store (Project 2).** Items, sales, NFC cards and QR pay codes live in `store_*` / `pay_codes` (migrations 0014–0017). A sale is one purchase by one kid; its lines snapshot names and prices. Phone purchases (`buy_item`) are charged at once and wait in the parents' to-hand-over list; register sales (`register_charge_code`, `register_charge_card`, `register_request` → `respond_store_request`) are handed over at the counter. `refund_sale` posts a new `store_refund` transaction and restocks. Sale changes emit a `store_sale` realtime event. Item photos: `POST /api/families/:familyId/store-items/photo` (parents, multipart `photo`) and `GET /api/families/:familyId/store-items/:itemId/photo`.
- **Trading (Project 3).** Kids buy and sell real US stocks/ETFs (long and short) and crypto (long only) at real prices with kinomy money (migrations 0019–0027, spec `docs/superpowers/specs/2026-12-03-trading-design.md`). All order, fill, short and margin rules are Postgres functions posting to the ledger; the kid's **Investing** account holds long cost basis plus short margin, and positions (quantities) live in `positions`. RPCs: `market_status`, `market_search`, `instrument`, `place_order` (PIN + idempotency key), `cancel_order`, `orders`, `portfolio`, `kid_portfolio`, `portfolio_history`, `watchlist`, `set_watchlist`, `leaderboard`, `set_trading_controls` (parents), `drawings` / `save_drawings`, `desk_layout` / `save_desk_layout`. **Prices and quantities are decimal strings** (`"0.12345678"`) in and out; money stays integer cents. Order changes emit an `order` realtime event. Chart bars: `GET /api/market/bars?family_id=<uuid>&symbol=<symbol>&range=1D|1W|1M|3M|1Y|5Y|ALL` → `{bars: [{t, o, h, l, c, v}]}`; `GET /api/market/quote?family_id=<uuid>&symbol=<symbol>` refreshes an unstreamed stock by REST and returns `instrument`. Live prices: send `{"type":"subscribe","family_id":…,"symbols":[…]}` (or `unsubscribe`, ≤ 50 symbols) on `/realtime` and receive `{type:"price", symbol, price, time, prev_close}` about once a second.
- **Market service.** `npm run market` (in `server/`) is a separate process: it streams Alpaca IEX trades (~30 symbols, by priority: open orders, shorts, longs, watchlists, popular list) and Coinbase trades into `service.ingest_trades`, which fills orders and runs margin calls in the database. It also keeps the market clock, syncs instruments daily at 06:00 New York, applies splits and records portfolio snapshots. One copy runs (advisory lock). Without `ALPACA_KEY_ID` / `ALPACA_SECRET_KEY` only crypto streams. **Stocks are off per family** until the operator runs `UPDATE families SET stocks_enabled = true WHERE id = '…';` (never exposed as an RPC; the free Alpaca feed is for the owner's own family only).
- **Push.** Notifications are written to an outbox in the same transaction. The push worker delivers them; APNs and FCM are stubbed (logged) until credentials exist.

## Error codes

Functions raise a stable snake_case code (`insufficient_funds`, `wallet_frozen`, `daily_limit_exceeded`, `not_a_member`, …), which the API maps to HTTP statuses in `server/src/errors.js`. PIN failures come back as `{ "ok": false, "error": "wrong_pin", "attempts_left": n }` or `pin_locked`.

## iPhone app

SwiftUI app in `ios/`. See [ios/README.md](ios/README.md) for building on a Mac and the Clerk dashboard setup.

## Web app

`web/` is a Vite + React Router SPA with the same screens as the phone app (Project 1): sign-in (Clerk), kid sign-in
by code, joining from an invite link, family switcher, PIN, home with Pay / Request / Send / Charge, savings, chores
(with photos), the parent's Kids page (invite QR, sign-in codes, allowance, limits, freeze, PIN reset, removal),
alerts and settings.

```sh
cd web && npm install
cp .env.example .env      # VITE_CLERK_PUBLISHABLE_KEY, the same key as the apps
npm run dev               # :5173, proxies /api, /auth and /realtime to the API on :8787
npm run build             # web/dist: the landing page at / and the app at /app, served by the API
```

- Two pages: the public landing page at `/` (`index.html`, `src/landing/`) and the app at `/app`
  (`app/index.html`, `src/main.jsx`, React Router `basename="/app"`). Old app paths (`/join`, `/kid-login`,
  `/invest`, …) redirect to the same path under `/app`.
- Same origin: the API serves `web/dist` (or `KINOMY_WEB_DIST`) with a CSP that allows Clerk's Frontend API host
  (read from `CLERK_PUBLISHABLE_KEY`).
- Browsers can't set headers on a WebSocket, so the web app sends the Clerk token as the subprotocols
  `kinomy, <token>`. The server only ever echoes back `kinomy`.
- Invite links: QR codes stay `kinomy://` for the phone app. The copyable links are
  `https://<host>/app/join?token=…` and `https://<host>/app/kid-login?code=…`, so a kid can also set up or sign in on a
  computer.
- Clerk production keys only work on the Clerk app's domain. To run locally, use a development instance's key.

### Demo data and local visual QA (development only)

To look at every screen without Clerk, seed a throwaway database with the Park family (parent Alex, teens Sam and
Jamie, with chores, a store, savings, a payment request and activity) and run both servers in dev-auth mode:

```sh
node scripts/seed-demo.js                                  # drops and recreates kinomy_demo (refuses in production)
(cd server && DATABASE_URL=postgres://kinomy_api:kinomy_api@127.0.0.1:54329/kinomy_demo KINOMY_DEV_AUTH=1 npm run dev)
(cd web && VITE_DEV_AUTH=1 npm run dev)
# open http://localhost:5173/app?dev_user=demo_alex   (or demo_sam, demo_jamie)
```

`KINOMY_DEV_AUTH=1` makes the API trust an `X-Dev-User` header, and the server refuses to start with it when
`NODE_ENV=production`. `VITE_DEV_AUTH=1` swaps Clerk for a small user picker, only under `vite serve`; production
builds never include it. The demo has no market data, so the trading desk shows no chart.
