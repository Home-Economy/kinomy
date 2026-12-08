// Candle intervals the bars endpoint accepts, with their length in seconds.
export const INTERVALS = {
  '5s': 5, '15s': 15, '1m': 60, '5m': 300, '15m': 900, '1h': 3600, '4h': 14400, '1d': 86400, '1w': 604800,
};

const LABELS = { '1d': '1D', '1w': '1W' };
export const intervalLabel = (id) => LABELS[id] ?? id;

export const INTERVAL_GROUPS = [
  ['Seconds', [['5s', '5s'], ['15s', '15s']]],
  ['Minutes', [['1m', '1m'], ['5m', '5m'], ['15m', '15m']]],
  ['Hours', [['1h', '1h'], ['4h', '4h']]],
  ['Days', [['1d', '1D'], ['1w', '1W']]],
];

export const isInterval = (v) => typeof v === 'string' && Object.hasOwn(INTERVALS, v);
