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
//
// Prices: a client sends {"type":"subscribe","family_id":…,"symbols":[…]}
// (or "unsubscribe"), at most 50 symbols per socket, and then receives
// {type:"price", symbol, price, time, prev_close} (prices as decimal strings,
// about once a second per symbol). Stock prices go only to members of a
// family with stocks switched on.
import { WebSocketServer } from 'ws';
import { asService, callApi } from './db.js';
import { userIdFromToken } from './auth.js';
import { events } from './events.js';

const MEMBERSHIP_REFRESH_MS = 60_000;
const MAX_SYMBOLS = 50;
const SYMBOL = /^[A-Z0-9.\-]{1,20}$/;

// family_id -> { stocks, expires }, so subscribing doesn't hit the database each time.
const stocksCache = new Map();
async function stocksEnabled(userId, familyId) {
  const hit = stocksCache.get(familyId);
  if (hit && hit.expires > Date.now()) return hit.stocks;
  const status = await callApi(userId, 'market_status', { family_id: familyId });
  const stocks = Boolean(status?.stocks_enabled);
  stocksCache.set(familyId, { stocks, expires: Date.now() + 60_000 });
  if (stocksCache.size > 10_000) stocksCache.clear();
  return stocks;
}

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
  if (event.type === 'transaction' || event.type === 'store_sale' || event.type === 'order') {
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
    maxPayload: 4096,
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

    // symbol -> whether this socket may get it if it's a stock.
    const subs = new Map();

    async function onSubscribe(msg) {
      const symbols = Array.isArray(msg.symbols) ? msg.symbols.filter((s) => typeof s === 'string' && SYMBOL.test(s)) : [];
      if (msg.type === 'unsubscribe') {
        for (const s of symbols) subs.delete(s);
        return;
      }
      if (!memberships.some((m) => m.family_id === msg.family_id)) return;
      const stocks = await stocksEnabled(userId, msg.family_id).catch(() => false);
      for (const s of symbols) {
        if (subs.size >= MAX_SYMBOLS && !subs.has(s)) break;
        subs.set(s, stocks || subs.get(s) === true);
      }
    }

    // After joining a family, the app sends "refresh" to start getting its events.
    ws.on('message', (data) => {
      const text = data.toString();
      if (text === 'refresh') return refresh();
      let msg;
      try {
        msg = JSON.parse(text);
      } catch {
        return;
      }
      if (msg?.type === 'subscribe' || msg?.type === 'unsubscribe') onSubscribe(msg).catch(() => {});
    });

    const onPrice = (p) => {
      if (ws.readyState !== ws.OPEN || !subs.has(p.s)) return;
      if (p.k !== 'crypto' && !subs.get(p.s)) return;
      ws.send(JSON.stringify({ type: 'price', symbol: p.s, price: p.p, time: p.t, prev_close: p.pc }));
    };
    events.on('price', onPrice);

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
      events.off('price', onPrice);
    });
  });

  return wss;
}
