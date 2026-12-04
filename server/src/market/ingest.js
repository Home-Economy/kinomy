// Buffers trades per symbol and flushes them every 250 ms as one
// service.ingest_trades call (which stores them and fills what they trigger).
// Also relays prices to the API's /realtime sockets over pg_notify
// (kinomy_prices), at most once a second per symbol.
import { asService } from '../db.js';
import { config } from './config.js';

export function createIngest({ isStockMarketOpen, log = console.log }) {
  const buffers = new Map(); // symbol -> { feed, source, trades: [{price, size, time}] }
  const lastRelay = new Map(); // symbol -> ms
  const pendingRelay = new Set();
  let flushing = false;
  let timer = null;

  function push(symbol, feed, trade, source = 'stream') {
    if (feed === 'alpaca' && !isStockMarketOpen()) return; // regular hours only
    if (!trade?.price || !trade?.time) return;
    let b = buffers.get(symbol);
    if (!b) {
      b = { feed, source, trades: [] };
      buffers.set(symbol, b);
    }
    b.trades.push({ price: String(trade.price), size: trade.size == null ? null : String(trade.size), time: trade.time });
  }

  async function flush() {
    if (flushing) return;
    flushing = true;
    try {
      const batch = [...buffers.entries()];
      buffers.clear();
      let alpacaLatest = null;
      for (const [symbol, b] of batch) {
        try {
          await asService((c) => c.query(
            'SELECT service.ingest_trades($1, $2::numeric[], $3::timestamptz[], $4::numeric[], $5)',
            [symbol, b.trades.map((t) => t.price), b.trades.map((t) => t.time), b.trades.map((t) => t.size), b.source]));
          pendingRelay.add(symbol);
          if (b.feed === 'alpaca') {
            const latest = b.trades.reduce((m, t) => (t.time > m ? t.time : m), b.trades[0].time);
            if (!alpacaLatest || latest > alpacaLatest) alpacaLatest = latest;
          }
        } catch (err) {
          log(`ingest ${symbol}: ${err.message}`);
        }
      }
      // Market orders on symbols without trades of their own wait for the
      // feed's watermark; move it with the stream.
      if (alpacaLatest) await heartbeat('alpaca', alpacaLatest);
      await relay();
    } finally {
      flushing = false;
    }
  }

  async function heartbeat(feed, time) {
    try {
      await asService((c) => c.query('SELECT service.feed_heartbeat($1, $2)', [feed, time]));
    } catch (err) {
      log(`heartbeat ${feed}: ${err.message}`);
    }
  }

  async function relay() {
    const now = Date.now();
    const due = [...pendingRelay].filter((s) => now - (lastRelay.get(s) || 0) >= config.relayMs);
    if (!due.length) return;
    try {
      await asService(async (c) => {
        const { rows } = await c.query('SELECT * FROM service.quotes($1)', [due]);
        for (const q of rows) {
          await c.query("SELECT pg_notify('kinomy_prices', $1)", [JSON.stringify({
            s: q.symbol, k: q.kind, p: q.price, t: q.price_time, pc: q.prev_close })]);
        }
      });
      for (const s of due) {
        pendingRelay.delete(s);
        lastRelay.set(s, now);
      }
    } catch (err) {
      log(`relay: ${err.message}`);
    }
  }

  return {
    push,
    heartbeat,
    flush,
    start() {
      timer = setInterval(() => flush().catch((err) => log(`flush: ${err.message}`)), config.flushMs);
    },
    async stop() {
      clearInterval(timer);
      await flush();
    },
  };
}
