// Rebuilds the kinomy_test database from scratch, applies every migration,
// then runs the pgTAP files in db/tests with pg_prove inside the db container.
import { spawnSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import pg from 'pg';
import { migrate } from './migrate.js';

const ADMIN_URL = process.env.ADMIN_DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:54329/kinomy';
const TEST_URL = process.env.TEST_DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:54329/kinomy_test';

const admin = new pg.Client({ connectionString: ADMIN_URL });
await admin.connect();
await admin.query('DROP DATABASE IF EXISTS kinomy_test WITH (FORCE)');
await admin.query('CREATE DATABASE kinomy_test');
await admin.end();

await migrate(TEST_URL, { log: () => {} });

const test = new pg.Client({ connectionString: TEST_URL });
await test.connect();
await test.query('CREATE EXTENSION IF NOT EXISTS pgtap');
await test.query(await readFile(new URL('../db/test-support/helpers.sql', import.meta.url), 'utf8'));
await test.end();

const files = process.argv.slice(2);
const targets = files.length ? files.map((f) => `/tests/${f.replace(/^.*\//, '')}`).join(' ') : '/tests/*.sql';
const result = spawnSync(
  'docker',
  ['compose', 'exec', '-T', 'db', 'sh', '-c', `pg_prove -U postgres -d kinomy_test --failures ${targets}`],
  { stdio: 'inherit' },
);
process.exit(result.status ?? 1);
