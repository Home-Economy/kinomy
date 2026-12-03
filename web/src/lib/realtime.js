// The realtime socket: small { type, id, family_id } events when something
// changes for this user; the app then refetches. The Clerk token goes in the
// subprotocol list ("kinomy", token) because browsers can't set headers here.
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
    ws.onopen = () => { attempt = 0; };
    ws.onmessage = (m) => {
      try { onEvent(JSON.parse(m.data)); } catch { /* ignore malformed */ }
    };
    ws.onclose = () => { ws = null; retry(); };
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
      if (ws?.readyState === WebSocket.OPEN) ws.send('refresh');
    },
    close() {
      closed = true;
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', onVisible);
      ws?.close();
    },
  };
}
