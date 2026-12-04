// The realtime socket: small { type, id, family_id } events when something
// changes for this user; the app then refetches. The Clerk token goes in the
// subprotocol list ("kinomy", token) because browsers can't set headers here.
//
// Live prices ride the same socket: subscribePrices() sends
// {"type":"subscribe","family_id","symbols"} and price messages
// ({type:"price", symbol, price, time, prev_close}) go to price listeners,
// not to onEvent. Subscriptions are reference-counted and re-sent after a
// reconnect.

let active = null; // the open connection's send(), if any
const priceRefs = new Map(); // `${familyId}|${symbol}` -> count
const priceListeners = new Set();

function sendJson(msg) {
  active?.(JSON.stringify(msg));
}

function resubscribeAll() {
  const byFamily = new Map();
  for (const key of priceRefs.keys()) {
    const [familyId, symbol] = key.split('|');
    if (!byFamily.has(familyId)) byFamily.set(familyId, []);
    byFamily.get(familyId).push(symbol);
  }
  for (const [familyId, symbols] of byFamily) sendJson({ type: 'subscribe', family_id: familyId, symbols });
}

/** Live prices for these symbols until the returned function is called. */
export function subscribePrices(familyId, symbols) {
  const added = [];
  for (const s of symbols) {
    const key = `${familyId}|${s}`;
    const n = priceRefs.get(key) || 0;
    priceRefs.set(key, n + 1);
    if (n === 0) added.push(s);
  }
  if (added.length) sendJson({ type: 'subscribe', family_id: familyId, symbols: added });
  return () => {
    const removed = [];
    for (const s of symbols) {
      const key = `${familyId}|${s}`;
      const n = (priceRefs.get(key) || 0) - 1;
      if (n <= 0) {
        priceRefs.delete(key);
        removed.push(s);
      } else priceRefs.set(key, n);
    }
    if (removed.length) sendJson({ type: 'unsubscribe', family_id: familyId, symbols: removed });
  };
}

/** Called with every price message; returns an unsubscribe function. */
export function onPrice(listener) {
  priceListeners.add(listener);
  return () => priceListeners.delete(listener);
}

export function connectRealtime(getToken, onEvent) {
  let ws = null;
  let closed = false;
  let attempt = 0;
  let timer = null;

  async function open() {
    if (closed) return;
    const token = await getToken().catch(() => null);
    if (closed) return;
    if (!token) return retry();
    const url = `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/realtime`;
    ws = new WebSocket(url, ['kinomy', token]);
    ws.onopen = () => {
      attempt = 0;
      active = (text) => { if (ws?.readyState === WebSocket.OPEN) ws.send(text); };
      resubscribeAll();
    };
    ws.onmessage = (m) => {
      let msg;
      try { msg = JSON.parse(m.data); } catch { return; /* ignore malformed */ }
      if (msg.type === 'price') {
        for (const l of priceListeners) l(msg);
        return;
      }
      onEvent(msg);
    };
    ws.onclose = () => { ws = null; active = null; retry(); };
  }

  function retry() {
    if (closed) return;
    // 1s, 2s, 4s ... up to 30s, with jitter.
    const delay = Math.min(30_000, 1000 * 2 ** attempt++) * (0.7 + Math.random() * 0.6);
    timer = setTimeout(open, delay);
  }

  // Reconnect promptly when the tab comes back (laptops sleep, phones background).
  function onVisible() {
    if (document.visibilityState === 'visible' && !ws && !closed) {
      clearTimeout(timer);
      attempt = 0;
      open();
    }
  }
  document.addEventListener('visibilitychange', onVisible);

  open();
  return {
    /** After joining a family, so the server starts sending its events. */
    refresh() {
      if (ws?.readyState === WebSocket.OPEN) {
        ws.send('refresh');
        // Membership changes are picked up by the server on refresh; prices too.
        setTimeout(resubscribeAll, 500);
      }
    },
    close() {
      closed = true;
      active = null;
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', onVisible);
      ws?.close();
    },
  };
}
