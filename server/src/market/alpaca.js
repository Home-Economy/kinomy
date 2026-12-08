// Alpaca market data (IEX): a trade stream limited to ~30 symbols, plus REST
// for latest trades, the market clock and the asset list.
import WebSocket from 'ws';
import { config, alpacaHeaders, hasAlpaca } from './config.js';
import { fetchJson, parseExact } from './json.js';

export function createAlpacaStream({ onTrade, log = console.log }) {
  let ws = null;
  let authed = false;
  let stopped = false;
  let backoff = 1000;
  let wanted = new Set();
  let subscribed = new Set();

  function send(msg) {
    if (ws?.readyState === WebSocket.OPEN) ws.send(JSON.stringify(msg));
  }

  function sync() {
    if (!authed) return;
    const add = [...wanted].filter((s) => !subscribed.has(s));
    const remove = [...subscribed].filter((s) => !wanted.has(s));
    if (remove.length) send({ action: 'unsubscribe', trades: remove });
    if (add.length) send({ action: 'subscribe', trades: add });
  }

  function connect() {
    if (stopped || !hasAlpaca()) return;
    authed = false;
    subscribed = new Set();
    ws = new WebSocket(config.alpacaStreamUrl);
    ws.on('message', (data) => {
      let msgs;
      try {
        msgs = parseExact(data.toString());
      } catch {
        return;
      }
      for (const m of Array.isArray(msgs) ? msgs : [msgs]) {
        if (m.T === 't') {
          onTrade({ symbol: m.S, price: m.p, size: m.s, time: m.t });
        } else if (m.T === 'success' && m.msg === 'connected') {
          send({ action: 'auth', key: config.alpacaKeyId, secret: config.alpacaSecret });
        } else if (m.T === 'success' && m.msg === 'authenticated') {
          authed = true;
          backoff = 1000;
          sync();
        } else if (m.T === 'subscription') {
          subscribed = new Set(m.trades || []);
          log(`alpaca: subscribed ${subscribed.size}`);
          sync();
        } else if (m.T === 'error') {
          log(`alpaca: error ${m.code} ${m.msg}`);
        }
      }
    });
    ws.on('close', () => {
      authed = false;
      if (stopped) return;
      log(`alpaca: disconnected, retrying in ${backoff / 1000}s`);
      setTimeout(connect, backoff);
      backoff = Math.min(backoff * 2, 60_000);
    });
    ws.on('error', (err) => log(`alpaca: ${err.message}`));
  }

  return {
    start: connect,
    stop() {
      stopped = true;
      ws?.close();
    },
    setSymbols(symbols) {
      wanted = new Set(symbols.slice(0, config.alpacaMaxSymbols));
      sync();
    },
    isStreamed: (symbol) => subscribed.has(symbol),
  };
}

// The latest IEX trade for a symbol not on the stream: {price, size, time} or null.
export async function latestTrade(symbol) {
  if (!hasAlpaca()) return null;
  const body = await fetchJson(
    `${config.alpacaDataUrl}/v2/stocks/${encodeURIComponent(symbol)}/trades/latest?feed=iex`,
    { headers: alpacaHeaders() });
  const t = body?.trade;
  return t ? { price: t.p, size: t.s, time: t.t } : null;
}

export async function clock() {
  return fetchJson(`${config.alpacaTradingUrl}/v2/clock`, { headers: alpacaHeaders() });
}

export async function assets() {
  return fetchJson(`${config.alpacaTradingUrl}/v2/assets?status=active&asset_class=us_equity`,
    { headers: alpacaHeaders(), timeoutMs: 60_000 });
}

// Forward and reverse splits with an ex-date in [start, end] for these symbols.
export async function splits(symbols, start, end) {
  if (!symbols.length) return [];
  const out = [];
  for (let i = 0; i < symbols.length; i += 100) {
    const params = new URLSearchParams({
      symbols: symbols.slice(i, i + 100).join(','), types: 'forward_split,reverse_split', start, end, limit: '1000',
    });
    const body = await fetchJson(`${config.alpacaDataUrl}/v1/corporate-actions?${params}`, { headers: alpacaHeaders() });
    const ca = body?.corporate_actions || {};
    for (const s of [...(ca.forward_splits || []), ...(ca.reverse_splits || [])]) {
      out.push({ symbol: s.symbol, exDate: s.ex_date, newRate: String(s.new_rate), oldRate: String(s.old_rate) });
    }
  }
  return out;
}

// Chart bars: [{t, o, h, l, c, v}] with prices as strings.
export async function bars(symbol, timeframe, start) {
  const out = [];
  let pageToken = '';
  do {
    const params = new URLSearchParams({ timeframe, start, feed: 'iex', limit: '10000', adjustment: 'split' });
    if (pageToken) params.set('page_token', pageToken);
    const body = await fetchJson(
      `${config.alpacaDataUrl}/v2/stocks/${encodeURIComponent(symbol)}/bars?${params}`, { headers: alpacaHeaders() });
    for (const b of body?.bars || []) {
      out.push({ t: Math.floor(Date.parse(b.t) / 1000), o: b.o, h: b.h, l: b.l, c: b.c, v: b.v });
    }
    pageToken = body?.next_page_token || '';
  } while (pageToken && out.length < 20_000);
  return out;
}

// Today's and yesterday's daily bars (IEX): {day: {o,h,l,c,v}, prev: {...}} or null.
export async function snapshot(symbol) {
  if (!hasAlpaca()) return null;
  const body = await fetchJson(
    `${config.alpacaDataUrl}/v2/stocks/${encodeURIComponent(symbol)}/snapshot?feed=iex`, { headers: alpacaHeaders() });
  if (!body) return null;
  return { day: body.dailyBar ?? null, prev: body.prevDailyBar ?? null };
}
