// One Postgres LISTEN connection for the whole process. The database emits
// on channel kinomy_events (only after commit) for every transaction and
// notification; realtime sockets and the push worker subscribe here.
import { EventEmitter } from 'node:events';
import pg from 'pg';

export const events = new EventEmitter();
events.setMaxListeners(0);

let client;
let stopped = false;

async function connect() {
  client = new pg.Client({
    connectionString: process.env.DATABASE_URL || 'postgres://kinomy_api:kinomy_api@127.0.0.1:54329/kinomy',
  });
  client.on('notification', (msg) => {
    try {
      events.emit('event', JSON.parse(msg.payload));
    } catch (err) {
      console.error('bad event payload', err.message);
    }
  });
  client.on('error', (err) => {
    console.error('event listener lost connection', err.message);
    reconnect();
  });
  await client.connect();
  await client.query('LISTEN kinomy_events');
  events.emit('connected');
}

function reconnect() {
  if (stopped) return;
  client?.removeAllListeners();
  client?.end().catch(() => {});
  setTimeout(() => connect().catch((err) => {
    console.error('event listener reconnect failed', err.message);
    reconnect();
  }), 2000);
}

export async function startEvents() {
  await connect();
}

export async function stopEvents() {
  stopped = true;
  await client?.end().catch(() => {});
}
