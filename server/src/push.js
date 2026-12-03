// Push worker. Claims undelivered notifications from the database outbox and
// sends them to the recipient's devices. Runs when a notification event
// arrives and every 15 seconds as a backstop.
//
// APNs and FCM are stubbed until we have credentials: the stub logs what
// would be sent. Replace sendApns / sendFcm with real senders; each returns
// 'sent', 'dead' (token no longer valid: the device is dropped) or 'failed'.
import { asService } from './db.js';
import { events } from './events.js';

const INTERVAL_MS = 15_000;

async function sendApns(row) {
  console.log(`[push:apns stub] ${row.push_token.slice(0, 8)}… ${row.title}: ${row.body}`);
  return 'sent';
}

async function sendFcm(row) {
  console.log(`[push:fcm stub] ${row.push_token.slice(0, 8)}… ${row.title}: ${row.body}`);
  return 'sent';
}

const SENDERS = { ios: sendApns, android: sendFcm };

let running = false;
let again = false;

async function drain() {
  if (running) {
    again = true;
    return;
  }
  running = true;
  try {
    do {
      again = false;
      const { rows } = await asService((c) => c.query('SELECT * FROM service.claim_pushes(100)'));
      for (const row of rows) {
        const send = SENDERS[row.platform];
        if (!send) continue;
        const outcome = await send(row).catch((err) => {
          console.error('push failed', err.message);
          return 'failed';
        });
        if (outcome === 'dead') {
          await asService((c) => c.query('SELECT service.drop_device($1)', [row.push_token]));
        }
      }
      if (rows.length === 100) again = true;
    } while (again);
  } catch (err) {
    console.error('push worker error', err.message);
  } finally {
    running = false;
  }
}

export function startPushWorker() {
  events.on('event', (e) => {
    if (e.type === 'notification') drain();
  });
  const timer = setInterval(drain, INTERVAL_MS);
  drain();
  return () => clearInterval(timer);
}
