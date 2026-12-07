// Chart styles for the price series: candles, hollow candles, Heikin Ashi,
// OHLC bars, line and area. Bars stay OHLC everywhere else (indicators,
// drawings, the legend); only what the main series draws changes.
import { AreaSeries, BarSeries, CandlestickSeries, LineSeries } from 'lightweight-charts';

const GAIN = '#34d399';
const LOSS = '#f87171';
const LINE = '#7b9bff';

export const CHART_TYPES = [
  ['candles', 'Candles'],
  ['hollow', 'Hollow candles'],
  ['heikin', 'Heikin Ashi'],
  ['bars', 'Bars'],
  ['line', 'Line'],
  ['area', 'Area'],
];
export const isChartType = (v) => CHART_TYPES.some(([id]) => id === v);

/** Adds the main price series for a style. */
export function addPriceSeries(chart, type) {
  switch (type) {
    case 'hollow':
      return chart.addSeries(CandlestickSeries, {
        upColor: 'rgba(0,0,0,0)', downColor: LOSS, borderUpColor: GAIN, borderDownColor: LOSS, wickUpColor: GAIN, wickDownColor: LOSS,
      });
    case 'bars':
      return chart.addSeries(BarSeries, { upColor: GAIN, downColor: LOSS, thinBars: false });
    case 'line':
      return chart.addSeries(LineSeries, { color: LINE, lineWidth: 2 });
    case 'area':
      return chart.addSeries(AreaSeries, { lineColor: LINE, topColor: 'rgba(123,155,255,0.35)', bottomColor: 'rgba(123,155,255,0)', lineWidth: 2 });
    default:
      return chart.addSeries(CandlestickSeries, {
        upColor: GAIN, downColor: LOSS, borderUpColor: GAIN, borderDownColor: LOSS, wickUpColor: GAIN, wickDownColor: LOSS,
      });
  }
}

const usesValue = (type) => type === 'line' || type === 'area';

function heikin(bar, prev) {
  const close = (bar.open + bar.high + bar.low + bar.close) / 4;
  const open = prev ? (prev.open + prev.close) / 2 : (bar.open + bar.close) / 2;
  return { time: bar.time, open, close, high: Math.max(bar.high, open, close), low: Math.min(bar.low, open, close) };
}

/** Series data for every bar. */
export function seriesData(bars, type) {
  if (usesValue(type)) return bars.map((b) => ({ time: b.time, value: b.close }));
  if (type === 'heikin') {
    const out = [];
    for (const b of bars) out.push(heikin(b, out.at(-1)));
    return out;
  }
  return bars;
}

/** The series point for the last bar, given the bars up to and including it. */
export function seriesPoint(bars, type) {
  const bar = bars.at(-1);
  if (usesValue(type)) return { time: bar.time, value: bar.close };
  if (type === 'heikin') {
    // Heikin Ashi depends on the previous HA bar; recompute a short tail.
    const tail = seriesData(bars.slice(-50), type);
    return tail.at(-1);
  }
  return bar;
}
