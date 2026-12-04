// Decides what streams. Stocks: ~30 Alpaca slots by priority (open orders,
// shorts, longs, watchlists, then the popular list). Crypto: everything
// wanted. Stock symbols with orders or shorts that don't fit are polled by
// REST every 5 s instead.
import { asService } from '../db.js';
import { config } from './config.js';

export function createSlots({ alpaca, coinbase, log = console.log }) {
  let overflow = new Set();
  let streamedStocks = new Set();
  let last = '';

  async function recompute() {
    const { rows } = await asService((c) => c.query('SELECT * FROM service.stream_wanted()'));
    const byPriority = (a, b) => a.priority - b.priority || (a.popular_rank ?? 1e9) - (b.popular_rank ?? 1e9)
      || a.symbol.localeCompare(b.symbol);
    const stocks = rows.filter((r) => r.feed === 'alpaca').sort(byPriority);
    const crypto = rows.filter((r) => r.feed === 'coinbase').map((r) => r.symbol);
    const streamed = stocks.slice(0, config.alpacaMaxSymbols).map((r) => r.symbol);
    streamedStocks = new Set(streamed);
    overflow = new Set(stocks.slice(config.alpacaMaxSymbols).filter((r) => r.priority <= 2).map((r) => r.symbol));
    alpaca.setSymbols(streamed);
    coinbase.setProducts(crypto);
    const summary = `${streamed.length} stocks, ${crypto.length} coins, ${overflow.size} polled`;
    if (summary !== last) log(`slots: ${summary}`);
    last = summary;
  }

  return {
    recompute,
    isStreamed: (symbol) => streamedStocks.has(symbol) && alpaca.isStreamed(symbol),
    polled: () => [...overflow],
  };
}
