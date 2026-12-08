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
import { asService } from './db.js';
import { userIdFromToken } from './auth.js';
import { events } from './events.js';

// Periodic fallback refresh (instant revocations already arrive via realtime_access).
const MEMBERSHIP_REFRESH_MS = 5 * 60_000;
const MAX_SYMBOLS = 50;
const SYMBOL = /^[A-Z0-9.\-]{1,20}$/;

async function loadMemberships(userId) {
  const { rows } = await asService((c) => c.query('SELECT * FROM service.realtime_memberships($1)', [userId]));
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

  // Symbol -> Set of socket price handlers so price broadcasts only visit
  // sockets subscribed to that symbol and JSON.stringify runs once per tick.
  const symbolListeners = new Map();
  const dispatchPrice = (p) => {
    const listeners = symbolListeners.get(p.s);
    if (!listeners || listeners.size === 0) return;
    const payload = JSON.stringify({ type: 'price', symbol: p.s, price: p.p, time: p.t, prev_close: p.pc });
    for (const send of listeners) send(p, payload);
  };
  events.on('price', dispatchPrice);

  wss.on('connection', (ws, userId) => {
    let memberships = [];
    let refreshVersion = 0;
    let verifiedUntil = 0;
    let pendingRefresh;
    let reconnectTimer;
    // Each symbol keeps the families that requested it.
    const subs = new Map();

    const sendPrice = (p, payload) => {
      if (ws.readyState !== ws.OPEN || Date.now() >= verifiedUntil) return;
      const families = subs.get(p.s);
      if (!families || !memberships.some((m) => families.has(m.family_id) && (p.k === 'crypto' || m.stocks_enabled))) return;
      ws.send(payload);
    };

    function addSymbolListener(symbol) {
      let set = symbolListeners.get(symbol);
      if (!set) {
        set = new Set();
        symbolListeners.set(symbol, set);
      }
      set.add(sendPrice);
    }

    function removeSymbolListener(symbol) {
      const set = symbolListeners.get(symbol);
      if (!set) return;
      set.delete(sendPrice);
      if (set.size === 0) symbolListeners.delete(symbol);
    }

    function refresh() {
      const version = ++refreshVersion;
      pendingRefresh = loadMemberships(userId).catch(() => []).then((fresh) => {
        if (version !== refreshVersion) return;
        memberships = fresh;
        verifiedUntil = Date.now() + 2 * MEMBERSHIP_REFRESH_MS;
        pendingRefresh = null;
      });
      return pendingRefresh;
    }

    refresh();
    const timer = setInterval(refresh, MEMBERSHIP_REFRESH_MS);

    function onSubscribe(msg) {
      const symbols = Array.isArray(msg.symbols) ? msg.symbols.filter((s) => typeof s === 'string' && SYMBOL.test(s)) : [];
      for (const symbol of symbols) {
        const families = subs.get(symbol);
        if (msg.type === 'unsubscribe') {
          if (msg.family_id == null) {
            subs.delete(symbol); // Older clients unsubscribe by symbol.
            removeSymbolListener(symbol);
          } else if (families?.delete(msg.family_id) && !families.size) {
            subs.delete(symbol);
            removeSymbolListener(symbol);
          }
        } else if (memberships.some((m) => m.family_id === msg.family_id)) {
          if (families) families.add(msg.family_id);
          else if (subs.size < MAX_SYMBOLS) {
            subs.set(symbol, new Set([msg.family_id]));
            addSymbolListener(symbol);
          }
        }
      }
    }

    ws.on('message', async (data) => {
      while (pendingRefresh) await pendingRefresh;
      const text = data.toString();
      if (text === 'refresh') return refresh();
      let msg;
      try {
        msg = JSON.parse(text);
      } catch {
        return;
      }
      if (msg?.type === 'subscribe' || msg?.type === 'unsubscribe') onSubscribe(msg);
    });

    const onConnected = () => {
      verifiedUntil = 0;
      clearTimeout(reconnectTimer);
      // Jitter reconnect refresh to prevent a DB pool stampede across all open sockets.
      reconnectTimer = setTimeout(() => { refresh(); }, Math.floor(Math.random() * 1500));
    };
    events.on('connected', onConnected);

    const onEvent = (event) => {
      if (event.type === 'realtime_access') {
        if (pendingRefresh || memberships.some((m) => m.family_id === event.family_id)) {
          memberships = memberships.filter((m) => m.family_id !== event.family_id);
          refresh();
        }
        return;
      }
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
      clearTimeout(reconnectTimer);
      for (const symbol of subs.keys()) removeSymbolListener(symbol);
      subs.clear();
      events.off('event', onEvent);
      events.off('connected', onConnected);
    });
  });

  return wss;
}
