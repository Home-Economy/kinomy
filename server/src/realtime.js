// Realtime: a WebSocket at /realtime. The native apps connect with
// "Authorization: Bearer <Clerk session token>"; browsers can't set headers on
// a WebSocket, so the web app sends the subprotocols "kinomy, <token>"
// instead (kept out of the URL so it never lands in access logs). Either way
// the client receives small events
// ({ type, id, family_id }) when something changes for it; it then refetches
// (home, activity, notifications). No balances or names go over the socket.
//
// Routing: a notification goes to its recipient's sockets; a transaction goes
// to the members whose accounts it touched and to the family's parents.
import { WebSocketServer } from 'ws';
import { asService } from './db.js';
import { userIdFromToken } from './auth.js';
import { events } from './events.js';

const MEMBERSHIP_REFRESH_MS = 60_000;

async function loadMemberships(userId) {
  const { rows } = await asService((c) => c.query('SELECT * FROM service.membership_ids_for($1)', [userId]));
  return rows;
}

function wants(memberships, event) {
  if (event.type === 'notification') {
    return memberships.some((m) => m.membership_id === event.membership_id);
  }
  if (event.type === 'store_item') {
    return memberships.some((m) => m.family_id === event.family_id);
  }
  if (event.type === 'transaction' || event.type === 'store_sale') {
    return memberships.some((m) =>
      (m.role === 'parent' && m.family_id === event.family_id) || event.membership_ids?.includes(m.membership_id));
  }
  return false;
}

function bearer(req) {
  const header = (req.headers.authorization || '').replace(/^Bearer\s+/i, '');
  if (header) return header;
  const protocols = (req.headers['sec-websocket-protocol'] || '').split(',').map((p) => p.trim());
  return protocols[0] === 'kinomy' ? protocols[1] || '' : '';
}

export function attachRealtime(server) {
  const wss = new WebSocketServer({
    noServer: true,
    maxPayload: 1024,
    // Echo only "kinomy", never the token.
    handleProtocols: (protocols) => (protocols.has('kinomy') ? 'kinomy' : false),
  });

  server.on('upgrade', async (req, socket, head) => {
    if (new URL(req.url, 'http://x').pathname !== '/realtime') return socket.destroy();
    const token = bearer(req);
    const userId = await userIdFromToken(token);
    if (!userId) {
      socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
      return socket.destroy();
    }
    wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, userId));
  });

  wss.on('connection', async (ws, userId) => {
    let memberships = await loadMemberships(userId).catch(() => []);
    const refresh = async () => {
      memberships = await loadMemberships(userId).catch(() => memberships);
    };
    const timer = setInterval(refresh, MEMBERSHIP_REFRESH_MS);

    // After joining a family, the app sends "refresh" to start getting its events.
    ws.on('message', (data) => {
      if (data.toString() === 'refresh') refresh();
    });

    const onEvent = (event) => {
      if (ws.readyState === ws.OPEN && wants(memberships, event)) {
        ws.send(JSON.stringify({ type: event.type, id: event.id, family_id: event.family_id }));
      }
    };
    events.on('event', onEvent);

    // Keep-alive so idle mobile connections are noticed.
    let alive = true;
    ws.on('pong', () => { alive = true; });
    const ping = setInterval(() => {
      if (!alive) return ws.terminate();
      alive = false;
      ws.ping();
    }, 30_000);

    ws.on('close', () => {
      clearInterval(timer);
      clearInterval(ping);
      events.off('event', onEvent);
    });
  });

  return wss;
}
