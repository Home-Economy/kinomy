// Chart indicators, computed from bars ({time, open, high, low, close, volume},
// oldest first). Pure functions returning [{time, value}] for Lightweight
// Charts. Display only.

export function sma(bars, n) {
  const out = [];
  let sum = 0;
  for (let i = 0; i < bars.length; i++) {
    sum += bars[i].close;
    if (i >= n) sum -= bars[i - n].close;
    if (i >= n - 1) out.push({ time: bars[i].time, value: sum / n });
  }
  return out;
}

function emaValues(values, n) {
  const k = 2 / (n + 1);
  const out = new Array(values.length).fill(null);
  if (values.length < n) return out;
  let prev = values.slice(0, n).reduce((a, b) => a + b, 0) / n; // seeded with the SMA
  out[n - 1] = prev;
  for (let i = n; i < values.length; i++) {
    prev = values[i] * k + prev * (1 - k);
    out[i] = prev;
  }
  return out;
}

export function ema(bars, n) {
  const vals = emaValues(bars.map((b) => b.close), n);
  return bars.flatMap((b, i) => (vals[i] == null ? [] : [{ time: b.time, value: vals[i] }]));
}

/** Wilder's RSI. */
export function rsi(bars, n = 14) {
  const out = [];
  if (bars.length <= n) return out;
  let gain = 0;
  let loss = 0;
  for (let i = 1; i <= n; i++) {
    const d = bars[i].close - bars[i - 1].close;
    if (d >= 0) gain += d; else loss -= d;
  }
  gain /= n;
  loss /= n;
  const value = () => (loss === 0 ? 100 : 100 - 100 / (1 + gain / loss));
  out.push({ time: bars[n].time, value: value() });
  for (let i = n + 1; i < bars.length; i++) {
    const d = bars[i].close - bars[i - 1].close;
    gain = (gain * (n - 1) + Math.max(d, 0)) / n;
    loss = (loss * (n - 1) + Math.max(-d, 0)) / n;
    out.push({ time: bars[i].time, value: value() });
  }
  return out;
}

export function macd(bars, fast = 12, slow = 26, signal = 9) {
  const closes = bars.map((b) => b.close);
  const f = emaValues(closes, fast);
  const s = emaValues(closes, slow);
  const line = [];
  for (let i = 0; i < bars.length; i++) {
    if (f[i] != null && s[i] != null) line.push({ time: bars[i].time, value: f[i] - s[i] });
  }
  const sig = emaValues(line.map((p) => p.value), signal);
  const signalLine = [];
  const histogram = [];
  line.forEach((p, i) => {
    if (sig[i] == null) return;
    signalLine.push({ time: p.time, value: sig[i] });
    histogram.push({ time: p.time, value: p.value - sig[i] });
  });
  return { macd: line, signal: signalLine, histogram };
}

/** Volume bars colored by the candle's direction. */
export function volume(bars, upColor, downColor) {
  return bars.map((b) => ({ time: b.time, value: b.volume, color: b.close >= b.open ? upColor : downColor }));
}

export const INDICATORS = [
  { id: 'volume', label: 'Volume' },
  { id: 'sma20', label: 'SMA 20' },
  { id: 'sma50', label: 'SMA 50' },
  { id: 'ema20', label: 'EMA 20' },
  { id: 'rsi', label: 'RSI 14' },
  { id: 'macd', label: 'MACD 12 26 9' },
];
