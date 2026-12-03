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
| Storage (chore photos) | BunnyCDN |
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

## Kid accounts made by parents (user decision, 2026-12-03)

Parents add kids on their own phone (Me → Kids → +). The server creates the kid's
Clerk login with no email and no password (a random, never-shown username,
`private_metadata.kinomy_managed_kid = true`), then `service.create_kid` adds the
membership. If the database step fails, the server deletes the login again.

Kids sign in by scanning a code from the parent's phone:

- Codes last 10 minutes, work once, and are stored only as a sha256 hash
  (`kid_login_codes`, with no client grants).
- A new code for a kid cancels that kid's older unused codes.
- `POST /auth/kid-login` (no session; 20 per 15 minutes per IP) trades the code for
  a 2-minute Clerk sign-in token, which the app redeems with `signInWithTicket`.
- No code is ever issued for, or redeemed by, a login that is a parent in any family.

The user also chose:

- **Signed out or a new phone:** the parent shows a new code (Kids → name → Sign-in code). Kids have no passwords.
- **Second family:** the already-signed-in kid scans that family's invite (Me → Join another family). One login, separate memberships.
- **Self sign-up stays:** kids may still create their own account (Apple, Google or username) and join with an invite code.

