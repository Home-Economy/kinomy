// Fills stream slots that no order, position or watchlist needs, and is what
// search shows before anything is typed. Order = rank.
export const POPULAR_STOCKS = [
  'SPY', 'QQQ', 'AAPL', 'NVDA', 'TSLA', 'MSFT', 'AMZN', 'GOOGL', 'META', 'NFLX',
  'AMD', 'DIS', 'NKE', 'KO', 'RBLX', 'SBUX', 'COIN', 'PLTR', 'UBER', 'SHOP',
  'MCD', 'WMT', 'COST', 'PEP', 'SNAP', 'SPOT', 'ABNB', 'HOOD', 'TQQQ', 'VOO',
];

export const POPULAR_CRYPTO = [
  'BTC-USD', 'ETH-USD', 'SOL-USD', 'DOGE-USD', 'XRP-USD', 'ADA-USD', 'AVAX-USD', 'LINK-USD', 'LTC-USD', 'DOT-USD',
  'SHIB-USD', 'BCH-USD', 'UNI-USD', 'XLM-USD', 'ATOM-USD', 'AAVE-USD', 'ETC-USD', 'FIL-USD', 'NEAR-USD', 'MATIC-USD',
];

export const popularRank = (symbol) => {
  const s = POPULAR_STOCKS.indexOf(symbol);
  if (s >= 0) return s + 1;
  const c = POPULAR_CRYPTO.indexOf(symbol);
  return c >= 0 ? c + 1 : null;
};
