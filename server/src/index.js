import http from 'node:http';
import { createApp } from './app.js';
import { attachRealtime } from './realtime.js';
import { startEvents, stopEvents } from './events.js';
import { startPushWorker } from './push.js';
import { pool } from './db.js';

const port = Number(process.env.PORT || 8787);

const server = http.createServer(createApp());
// Keep connections alive longer than upstream reverse proxies (Traefik/nginx)
// to avoid premature socket resets on mobile clients.
server.keepAliveTimeout = 65_000;
server.headersTimeout = 66_000;
attachRealtime(server);
await startEvents();
const stopPush = startPushWorker();

server.listen(port, () => console.log(`kinomy api on :${port}`));

async function shutdown() {
  stopPush();
  server.close();
  await stopEvents();
  await pool.end();
  process.exit(0);
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
