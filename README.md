# kinomy

A family economy app: parents are the central bank, teens earn, spend, send, save and (later) invest pretend money.
Design: [docs/kinomy-design.md](docs/kinomy-design.md). Changes and calls: [docs/decisions.md](docs/decisions.md).

## Layout

| Path | What |
|---|---|
| `db/migrations` | Postgres schema, row-level security, and every money function (`api.*`) |
| `db/tests` | pgTAP tests (each file runs in a rolled-back transaction) |
| `db/tests-node` | Concurrency tests on real parallel connections (Node test runner) |
| `server` | Express API: Clerk auth, RPC to `api.*`, realtime socket, push worker, webhooks, photos |
| `ios`, `android` | Native apps (next) |

## Run it locally

```sh
npm install && (cd server && npm install)
npm run db:up         # Postgres 17 + pg_cron + pgTAP in Docker, on 127.0.0.1:54329
npm run db:migrate    # apply db/migrations to the kinomy database
npm run test:db       # fresh kinomy_test database, all pgTAP + concurrency tests

cp server/.env.example server/.env   # add Clerk keys, or set KINOMY_DEV_AUTH=1 for local-only testing
(cd server && npm run dev)           # API on :8787
```

## How the backend fits together

- **Money only moves inside Postgres.** Each action is one `SECURITY DEFINER` function in the `api` schema. It checks membership and role, the PIN, the idempotency key, balances, the freeze, and the daily limit, then posts a double-entry transaction and writes notifications, all in one database transaction. Clients can only `SELECT` (filtered by RLS) and call `api.*`.
- **Ledger invariants are enforced by the database itself.** Entries are immutable. Every transaction sums to zero (checked at commit). Cached balances change only through entries. Kid balances can't go below zero. Only the treasury may go negative.
- **The API is thin.** It verifies the Clerk session, then per request runs `BEGIN; SET LOCAL ROLE kinomy_user; set_config('request.jwt.claims', {"sub": <clerk id>})` and calls `api.<fn>`. The apps call `POST /api/rpc/<fn>` with the arguments listed in `server/src/routes/rpc.js`.
- **Realtime.** Committed changes `pg_notify` on `kinomy_events`. The API pushes small `{type, id, family_id}` events over `wss://…/realtime` to the right members, and the apps refetch.
- **Jobs.** pg_cron runs `internal.run_jobs()` every 15 minutes. It creates chore occurrences, expires missed chores, pays allowances, accrues interest daily, and pays it monthly. Every step is idempotent.
- **Push.** Notifications are written to an outbox in the same transaction. The push worker delivers them; APNs and FCM are stubbed (logged) until credentials exist.

## Error codes

Functions raise a stable snake_case code (`insufficient_funds`, `wallet_frozen`, `daily_limit_exceeded`, `not_a_member`, …), which the API maps to HTTP statuses in `server/src/errors.js`. PIN failures come back as `{ "ok": false, "error": "wrong_pin", "attempts_left": n }` or `pin_locked`.

## iPhone app

SwiftUI app in `ios/`. See [ios/README.md](ios/README.md) for building on a Mac and the Clerk dashboard setup.
