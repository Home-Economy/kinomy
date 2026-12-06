# Deploying kinomy

`docker-compose.prod.yml` runs the whole backend from one image (`Dockerfile`):

| Service   | What it does                                                        | Copies |
|-----------|---------------------------------------------------------------------|--------|
| `db`      | Postgres 17 with pg_cron (the `db/docker` image)                    | 1      |
| `migrate` | Applies new `db/migrations` as the superuser, sets the API role's password, then exits | one-shot |
| `api`     | Express API, realtime socket and the built web app on port 8787     | 1      |
| `market`  | Streams Alpaca/Coinbase trades and fills orders                     | exactly 1 |

`api` and `market` start only after `migrate` exits successfully. A failed migration rolls back
and blocks the release, so the old containers keep running.

## Coolify

1. New resource → Docker Compose → this repo, compose file `docker-compose.prod.yml`.
2. Paste the variables from `deploy/.env.example`, with real values. `POSTGRES_PASSWORD` only takes
   effect when the database volume is first created; `KINOMY_API_PASSWORD` is applied on every deploy.
3. Give the `api` service the domains `https://kinomy.jiayangchen.com,https://api.kinomy.jiayangchen.com`
   (port 8787). `kinomy.jiayangchen.com` is the website: the landing page at `/` and the web app at `/app`
   (it's also the Clerk production domain). `api.kinomy.jiayangchen.com` is the host the Android release
   build calls. Both need a DNS record pointing at the server. The other services get no domain.
4. Deploy.

Without Coolify: `docker compose -f docker-compose.prod.yml --env-file deploy/.env up -d --build`.

## Before each release

- Back up the database first: `docker compose -f docker-compose.prod.yml exec db pg_dump -U postgres -Fc kinomy > kinomy-$(date +%F).dump`.
- Migrations are forward-only. To undo one, restore the backup.

## Operations

- The market service keeps a Postgres advisory lock. A second copy exits at once. If it loses its lock
  connection it exits with code 1 and the restart policy brings it back. Don't scale it.
- Stocks are off per family. Turn them on for the owner's family only (Alpaca's free feed terms):
  `docker compose -f docker-compose.prod.yml exec db psql -U postgres -d kinomy -c "UPDATE families SET stocks_enabled = true WHERE id = '<family uuid>';"`
- Photos live in the `kinomy-uploads` volume on the server. Back it up along with the database.
- Point the Clerk webhook at `https://api.kinomy.jiayangchen.com/webhooks/clerk`.
