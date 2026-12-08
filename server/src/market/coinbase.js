// Coinbase Exchange public feed (no key): the matches channel for trades and
// the heartbeat channel to prove the feed is alive; REST for products and
// candles. Prices arrive as strings.
import WebSocket from 'ws';
import { config } from './config.js';
import { fetchJson, parseExact } from './json.js';

export function createCoinbaseStream({ onTrade, onHeartbeat, log = console.log }) {
  let ws = null;
  let open = false;
  let stopped = false;
  let backoff = 1000;
  let wanted = new Set();
  let subscribed = new Set();

  function send(msg) {
    if (ws?.readyState === WebSocket.OPEN) ws.send(JSON.stringify(msg));
  }

  function sync() {
    if (!open) return;
    const add = [...wanted].filter((s) => !subscribed.has(s));
    const remove = [...subscribed].filter((s) => !wanted.has(s));
    if (remove.length) send({ type: 'unsubscribe', product_ids: remove, channels: ['matches', 'heartbeat'] });
    if (add.length) send({ type: 'subscribe', product_ids: add, channels: ['matches', 'heartbeat'] });
  }

  function connect() {
    if (stopped) return;
    subscribed = new Set();
    ws = new WebSocket(config.coinbaseWsUrl);
    ws.on('open', () => {
      open = true;
      backoff = 1000;
      sync();
    });
    ws.on('message', (data) => {
      let m;
      try {
        m = parseExact(data.toString());
      } catch {
        return;
      }
      if (m.type === 'match' || m.type === 'last_match') {
        onTrade({ symbol: m.product_id, price: m.price, size: m.size, time: m.time });
      } else if (m.type === 'heartbeat') {
        onHeartbeat(m.time);
      } else if (m.type === 'subscriptions') {
        const matches = (m.channels || []).find((c) => c.name === 'matches');
        subscribed = new Set(matches?.product_ids || []);
        log(`coinbase: subscribed ${subscribed.size}`);
      } else if (m.type === 'error') {
        log(`coinbase: error ${m.message} ${m.reason || ''}`);
      }
    });
    ws.on('close', () => {
      open = false;
      if (stopped) return;
      log(`coinbase: disconnected, retrying in ${backoff / 1000}s`);
      setTimeout(connect, backoff);
      backoff = Math.min(backoff * 2, 60_000);
    });
    ws.on('error', (err) => log(`coinbase: ${err.message}`));
  }

  return {
    start: connect,
    stop() {
      stopped = true;
      ws?.close();
    },
    setProducts(products) {
      wanted = new Set(products);
      sync();
    },
  };
}

export async function products() {
  return fetchJson(`${config.coinbaseRestUrl}/products`, { timeoutMs: 30_000 });
}

export async function currencies() {
  return fetchJson(`${config.coinbaseRestUrl}/currencies`, { timeoutMs: 30_000 });
}

export async function latestTrade(productId) {
  const rows = await fetchJson(`${config.coinbaseRestUrl}/products/${encodeURIComponent(productId)}/trades?limit=1`);
  const t = rows?.[0];
  return t ? { price: t.price, size: t.size, time: t.time } : null;
}

// Candles (≤ 300 per call), oldest first: [{t, o, h, l, c, v}].
// Fetches chunks with bounded concurrency (4) to stay under Coinbase's 10 req/s
// public limit while cutting multi-chunk ranges (1Y/5Y/ALL/4h) by ~3-4x.
export async function candles(productId, granularity, startSec, endSec) {
  const step = granularity * 300;
  const windows = [];
  for (let from = startSec; from < endSec; from += step) {
    windows.push([from, Math.min(from + step, endSec)]);
  }
  const out = [];
  const encoded = encodeURIComponent(productId);
  const concurrency = Math.min(4, windows.length || 1);
  let nextIdx = 0;

  async function worker() {
    while (nextIdx < windows.length) {
      const [from, to] = windows[nextIdx++];
      const params = new URLSearchParams({
        granularity: String(granularity),
        start: new Date(from * 1000).toISOString(),
        end: new Date(to * 1000).toISOString(),
      });
      const rows = await fetchJson(`${config.coinbaseRestUrl}/products/${encoded}/candles?${params}`);
      // Coinbase rows: [time, low, high, open, close, volume], newest first.
      for (const r of rows || []) out.push({ t: Number(r[0]), l: r[1], h: r[2], o: r[3], c: r[4], v: r[5] });
    }
  }

  await Promise.all(Array.from({ length: concurrency }, worker));
  const seen = new Set();
  return out.filter((b) => !seen.has(b.t) && seen.add(b.t)).sort((a, b) => a.t - b.t);
}

// 24-hour stats: {open, high, low, last, volume, volume_30day} as strings (volume in coins).
export async function stats(productId) {
  return fetchJson(`${config.coinbaseRestUrl}/products/${encodeURIComponent(productId)}/stats`);
}
