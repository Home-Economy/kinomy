// Applies db/migrations/*.sql in filename order. Each file runs in its own
// transaction and is recorded in public.schema_migrations.
import { readdir, readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import pg from 'pg';

const MIGRATIONS_DIR = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'db', 'migrations');
export const DEFAULT_URL = 'postgres://postgres:postgres@127.0.0.1:54329/kinomy';

export async function migrate(databaseUrl = process.env.DATABASE_URL || DEFAULT_URL, { log = console.log } = {}) {
  const client = new pg.Client({ connectionString: databaseUrl });
  await client.connect();
  try {
    await client.query(`CREATE TABLE IF NOT EXISTS public.schema_migrations (
      name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())`);
    const { rows } = await client.query('SELECT name FROM public.schema_migrations');
    const applied = new Set(rows.map((r) => r.name));
    const files = (await readdir(MIGRATIONS_DIR)).filter((f) => f.endsWith('.sql')).sort();
    for (const file of files) {
      if (applied.has(file)) continue;
      const sql = await readFile(path.join(MIGRATIONS_DIR, file), 'utf8');
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('INSERT INTO public.schema_migrations (name) VALUES ($1)', [file]);
        await client.query('COMMIT');
        log(`applied ${file}`);
      } catch (err) {
        await client.query('ROLLBACK');
        err.message = `${file}: ${err.message}`;
        throw err;
      }
    }
  } finally {
    await client.end();
  }
}

// Production: give the API role its login password (migrations create it
// NOLOGIN). Runs every time, so changing KINOMY_API_PASSWORD rotates it.
export async function setApiPassword(password, databaseUrl = process.env.DATABASE_URL || DEFAULT_URL) {
  const client = new pg.Client({ connectionString: databaseUrl });
  await client.connect();
  try {
    await client.query(`ALTER ROLE kinomy_api WITH LOGIN PASSWORD ${client.escapeLiteral(password)}`);
  } finally {
    await client.end();
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  migrate()
    .then(() => process.env.KINOMY_API_PASSWORD && setApiPassword(process.env.KINOMY_API_PASSWORD))
    .catch((err) => {
      console.error(err.message);
      process.exit(1);
    });
}
