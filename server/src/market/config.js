// Market service settings, from the environment (server/.env).
export const config = {
  alpacaKeyId: process.env.ALPACA_KEY_ID || '',
  alpacaSecret: process.env.ALPACA_SECRET_KEY || '',
  // Trading API (clock, assets). Paper keys work against the paper host.
  alpacaTradingUrl: process.env.ALPACA_TRADING_URL || 'https://paper-api.alpaca.markets',
  alpacaDataUrl: process.env.ALPACA_DATA_URL || 'https://data.alpaca.markets',
  alpacaStreamUrl: process.env.ALPACA_STREAM_URL || 'wss://stream.data.alpaca.markets/v2/iex',
  alpacaMaxSymbols: Number(process.env.ALPACA_MAX_SYMBOLS || 30),
  coinbaseRestUrl: process.env.COINBASE_REST_URL || 'https://api.exchange.coinbase.com',
  coinbaseWsUrl: process.env.COINBASE_WS_URL || 'wss://ws-feed.exchange.coinbase.com',
  // Alpaca exchange codes we allow (no OTC).
  exchanges: new Set(['NYSE', 'NASDAQ', 'ARCA', 'BATS', 'AMEX']),
  flushMs: 250,
  slotsMs: 10_000,
  clockMs: 60_000,
  pollMs: 5_000,
  snapshotMs: 5 * 60_000,
  relayMs: 1_000,
};

export const hasAlpaca = () => Boolean(config.alpacaKeyId && config.alpacaSecret);

export const alpacaHeaders = () => ({
  'APCA-API-KEY-ID': config.alpacaKeyId,
  'APCA-API-SECRET-KEY': config.alpacaSecret,
});
