// A Lightweight Charts candlestick chart for one symbol: range buttons,
// indicators (overlays on the price pane, RSI/MACD in their own panes),
// volume, a live last candle, a crosshair legend, and drawing tools saved
// per symbol. Numbers here are for drawing only.
import { useAuth } from '@clerk/react';
import { useEffect, useMemo, useRef, useState } from 'react';
import { ColorType, CrosshairMode, HistogramSeries, LineSeries, createChart } from 'lightweight-charts';
import { ErrorText, Spinner } from '../../../components/ui.jsx';
import { rpc } from '../../../lib/api.js';
import { RANGES, changePct, fetchBars, formatPct, formatPrice, tone, usePrice } from '../../../lib/market.js';
import { ema, macd, rsi, sma, volume } from './indicators.js';
import { DrawingManager } from './drawings/tools.js';
import DrawingToolbar from './DrawingToolbar.jsx';
import IndicatorMenu from './IndicatorMenu.jsx';
import IntervalMenu from './IntervalMenu.jsx';
import { INTERVALS } from './intervals.js';
import ChartTypeMenu from './ChartTypeMenu.jsx';
import { addPriceSeries, seriesData, seriesPoint } from './chartTypes.js';

const THEME = {
  layout: {
    background: { type: ColorType.Solid, color: '#161a26' },
    textColor: '#98a0b3',
    fontFamily: 'Inter, system-ui, sans-serif',
    attributionLogo: false,
    panes: { separatorColor: '#232a3b', separatorHoverColor: '#2c3449' },
  },
  grid: { vertLines: { color: '#1f2533' }, horzLines: { color: '#1f2533' } },
  crosshair: { mode: CrosshairMode.Normal },
  rightPriceScale: { borderColor: '#232a3b' },
  timeScale: { borderColor: '#232a3b', timeVisible: true, secondsVisible: false },
  autoSize: true,
};
const OVERLAYS = { sma20: ['#f5c542', (b) => sma(b, 20)], sma50: ['#d9833f', (b) => sma(b, 50)], ema20: ['#c084fc', (b) => ema(b, 20)] };

// Keep writes for the same symbol in order even when its panel is remounted.
const drawingSaves = new Map();

function saveDrawings(key, symbol, draft) {
  const previous = drawingSaves.get(key) ?? Promise.resolve();
  const save = previous.catch(() => {}).then(async () => {
    await rpc('save_drawings', { symbol, drawings: draft.drawings });
    try {
      if (sessionStorage.getItem(key) === draft.serialized) sessionStorage.removeItem(key);
    } catch { /* Storage is optional once the server has saved the drawings. */ }
  });
  drawingSaves.set(key, save);
  const release = () => {
    if (drawingSaves.get(key) === save) drawingSaves.delete(key);
  };
  save.then(release, release);
  return save;
}

export default function ChartPanel({ familyId, symbol, range: rangeProp, onRangeChange, interval: intervalProp, onIntervalChange, chartType: typeProp, onChartTypeChange, indicators: indProp, onIndicatorsChange, drawingsEnabled = true, className = '' }) {
  const { userId } = useAuth();
  const box = useRef(null);
  const chartRef = useRef(null);
  const candleRef = useRef(null);
  const volRef = useRef(null);
  const extraRef = useRef([]);
  const drawRef = useRef(null);
  const retryDrawings = useRef(null);
  const liveBars = useRef([]); // the bars plus live updates, for the last candle
  const [rangeLocal, setRangeLocal] = useState('1D');
  const [indLocal, setIndLocal] = useState(['volume']);
  const [intervalLocal, setIntervalLocal] = useState(null);
  const range = rangeProp ?? rangeLocal;
  const interval = intervalProp !== undefined ? intervalProp : intervalLocal;
  const setInterval_ = onIntervalChange ?? setIntervalLocal;
  const [typeLocal, setTypeLocal] = useState('candles');
  const chartType = typeProp ?? typeLocal;
  const setChartType = onChartTypeChange ?? setTypeLocal;
  const indicators = indProp ?? indLocal;
  const setRange = onRangeChange ?? setRangeLocal;
  const setIndicators = onIndicatorsChange ?? setIndLocal;
  const [bars, setBars] = useState(null);
  const [error, setError] = useState(null);
  const [legend, setLegend] = useState(null);
  const [tool, setTool] = useState(null);
  const [magnet, setMagnet] = useState(false);
  const [selected, setSelected] = useState(false);
  const [drawingSaveFailed, setDrawingSaveFailed] = useState(false);
  const live = usePrice(familyId, symbol);

  // The chart, once per mount.
  useEffect(() => {
    const chart = createChart(box.current, THEME);
    chartRef.current = chart;
    chart.subscribeCrosshairMove((p) => {
      // The legend always shows the OHLC bar, whatever the style draws.
      const bar = p?.time != null && p.seriesData?.size ? liveBars.current.find((b) => b.time === p.time) : null;
      setLegend(bar ?? null);
    });
    return () => {
      chart.remove();
      chartRef.current = null;
      candleRef.current = null;
      volRef.current = null;
      extraRef.current = [];
    };
  }, []);

  // The price series for the chosen style (swapped in place on change).
  useEffect(() => {
    const chart = chartRef.current;
    const series = addPriceSeries(chart, chartType);
    candleRef.current = series;
    return () => {
      if (chartRef.current === chart) chart.removeSeries(series);
      candleRef.current = null;
    };
  }, [chartType]);

  // Keep the latest unsaved drawing edit in this tab across reloads.
  useEffect(() => {
    if (!drawingsEnabled || !userId || !chartRef.current) return undefined;
    const key = `kinomy:drawing-draft:${userId}:${symbol}`;
    let alive = true;
    let draft = null;
    let edited = false;
    let saveTimer = null;
    setDrawingSaveFailed(false);

    function flush() {
      clearTimeout(saveTimer);
      saveTimer = null;
      if (!draft) return;
      const saving = draft;
      saveDrawings(key, symbol, saving).then(() => {
        if (draft !== saving) return;
        draft = null;
        if (alive) setDrawingSaveFailed(false);
      }).catch(() => {
        if (alive && draft === saving) setDrawingSaveFailed(true);
      });
    }

    retryDrawings.current = flush;
    const m = new DrawingManager({
      chart: chartRef.current,
      series: candleRef.current,
      container: box.current,
      onToolDone: () => setTool(null),
      onChange: (drawings) => {
        setSelected(Boolean(m.selectedId));
        edited = true;
        const serialized = JSON.stringify({ drawings, id: crypto.randomUUID() });
        draft = { drawings: JSON.parse(serialized).drawings, serialized };
        try {
          sessionStorage.setItem(key, serialized);
        } catch {
          flush();
          return;
        }
        clearTimeout(saveTimer);
        saveTimer = setTimeout(flush, 1000);
      },
    });
    drawRef.current = m;
    const onDown = () => setTimeout(() => alive && setSelected(Boolean(m.selectedId)), 0);
    const el = box.current;
    el.addEventListener('pointerdown', onDown);

    try {
      const serialized = sessionStorage.getItem(key);
      const stored = serialized && JSON.parse(serialized);
      if (Array.isArray(stored?.drawings)) draft = { drawings: stored.drawings, serialized };
    } catch { /* Fall back to the server copy if local storage is unavailable. */ }
    if (draft) {
      m.setDrawings(JSON.parse(draft.serialized).drawings);
      flush();
    } else {
      rpc('drawings', { symbol }).then((r) => {
        if (alive && !edited) m.setDrawings(r.drawings);
      }).catch(() => {});
    }

    return () => {
      alive = false;
      el.removeEventListener('pointerdown', onDown);
      if (saveTimer) flush();
      m.destroy();
      drawRef.current = null;
      retryDrawings.current = null;
    };
  }, [symbol, drawingsEnabled, userId, chartType]);

  useEffect(() => { drawRef.current?.setTool(tool); }, [tool]);
  useEffect(() => { drawRef.current?.setMagnet(magnet); }, [magnet]);

  // Bars for the symbol and range.
  useEffect(() => {
    let alive = true;
    fetchBars(familyId, symbol, range, interval)
      .then((b) => { if (alive) { setBars(b); setError(null); } })
      .catch((err) => { if (alive) { setBars([]); setError(err); } });
    return () => { alive = false; };
  }, [familyId, symbol, range, interval]);

  // Seconds on the time axis for sub-minute candles.
  useEffect(() => {
    chartRef.current?.applyOptions({ timeScale: { secondsVisible: Boolean(interval && INTERVALS[interval] < 60) } });
  }, [interval]);

  // Candles and indicators whenever bars or the indicator list change.
  useEffect(() => {
    const chart = chartRef.current;
    if (!chart || !bars) return;
    liveBars.current = bars.slice();
    candleRef.current.setData(seriesData(bars, chartType));
    candleRef.current.applyOptions({
      priceFormat: { type: 'price', precision: bars.at(-1)?.close < 1 ? 6 : 2, minMove: bars.at(-1)?.close < 1 ? 0.000001 : 0.01 },
    });
    for (const s of extraRef.current) chart.removeSeries(s);
    extraRef.current = [];
    volRef.current = null;
    const add = (type, opts, pane = 0) => {
      const s = chart.addSeries(type, { priceLineVisible: false, lastValueVisible: false, ...opts }, pane);
      extraRef.current.push(s);
      return s;
    };
    if (indicators.includes('volume')) {
      const v = add(HistogramSeries, { priceScaleId: 'vol', priceFormat: { type: 'volume' } });
      v.priceScale().applyOptions({ scaleMargins: { top: 0.8, bottom: 0 } });
      v.setData(volume(bars, 'rgba(52,211,153,0.35)', 'rgba(248,113,113,0.35)'));
      volRef.current = v;
    }
    for (const [id, [color, fn]] of Object.entries(OVERLAYS)) {
      if (indicators.includes(id)) add(LineSeries, { color, lineWidth: 1.5 }).setData(fn(bars));
    }
    let pane = 1;
    if (indicators.includes('rsi')) {
      const r = add(LineSeries, { color: '#7b9bff', lineWidth: 1.5, lastValueVisible: true }, pane);
      r.setData(rsi(bars));
      r.createPriceLine({ price: 70, color: '#98a0b3', lineStyle: 2, lineWidth: 1, axisLabelVisible: false });
      r.createPriceLine({ price: 30, color: '#98a0b3', lineStyle: 2, lineWidth: 1, axisLabelVisible: false });
      pane += 1;
    }
    if (indicators.includes('macd')) {
      const m = macd(bars);
      add(HistogramSeries, {}, pane).setData(m.histogram.map((p) => ({ ...p, color: p.value >= 0 ? 'rgba(52,211,153,0.5)' : 'rgba(248,113,113,0.5)' })));
      add(LineSeries, { color: '#7b9bff', lineWidth: 1.5 }, pane).setData(m.macd);
      add(LineSeries, { color: '#d9833f', lineWidth: 1.5 }, pane).setData(m.signal);
    }
    const panes = chart.panes();
    for (let i = 1; i < panes.length; i++) panes[i].setHeight(110);
    drawRef.current?.setBars(liveBars.current);
    chart.timeScale().fitContent();
  }, [bars, indicators, chartType]);

  // The live price moves the last candle (or starts a new one).
  useEffect(() => {
    const lb = liveBars.current;
    if (!live?.price || !lb.length || !candleRef.current) return;
    const price = Number(live.price);
    const t = Math.floor(Date.parse(live.time) / 1000);
    if (!Number.isFinite(price) || !Number.isFinite(t)) return;
    const last = lb.at(-1);
    const step = interval ? INTERVALS[interval] : lb.length > 1 ? last.time - lb.at(-2).time : 60;
    if (t < last.time) return;
    const bucket = interval && step < 7 * 86400
      ? Math.floor(t / step) * step
      : last.time + Math.floor((t - last.time) / step) * step;
    if (bucket < last.time) return;
    const bar = bucket === last.time
      ? { ...last, high: Math.max(last.high, price), low: Math.min(last.low, price), close: price }
      : { time: bucket, open: last.close, high: Math.max(last.close, price), low: Math.min(last.close, price), close: price, volume: 0 };
    if (bucket === last.time) lb[lb.length - 1] = bar;
    else lb.push(bar);
    try {
      candleRef.current.update(seriesPoint(lb, chartType));
    } catch { /* an out-of-order update is ignored */ }
  }, [live, bars]); // eslint-disable-line react-hooks/exhaustive-deps

  const first = bars?.[0];
  const shown = legend ?? bars?.at(-1);
  const pct = useMemo(() => (shown && first ? changePct(shown.close, first.open) : null), [shown, first]);

  return (
    <div className={`flex h-full min-h-0 flex-col overflow-hidden rounded-tile bg-surface ring-1 ring-inset ring-edge ${className}`}>
      <div className="flex flex-wrap items-center gap-1 border-b border-divider px-2 py-1.5">
        <div className="flex gap-0.5" role="radiogroup" aria-label="Chart range">
          {RANGES.map((r) => (
            <button key={r} type="button" role="radio" aria-checked={!interval && range === r} onClick={() => { setRange(r); if (interval) setInterval_(null); }}
              className={`h-8 rounded-lg px-2.5 text-[13px] font-semibold ${!interval && range === r ? 'bg-surface-2 text-ink' : 'text-muted hover:text-ink'}`}>
              {r}
            </button>
          ))}
        </div>
        <span className="mx-1 h-5 w-px bg-divider" />
        <IntervalMenu value={interval} onChange={setInterval_} />
        <ChartTypeMenu value={chartType} onChange={setChartType} />
        <IndicatorMenu value={indicators} onChange={setIndicators} />
        {drawingSaveFailed && (
          <button type="button" className="rounded-lg px-2 py-1 text-sm text-loss"
            onClick={() => retryDrawings.current?.()}>
            Drawings couldn’t sync. Retry
          </button>
        )}
        {shown && (
          <p className="ml-auto truncate px-2 text-[12px] tabular-nums text-muted">
            O <span className="text-ink">{formatPrice(shown.open)}</span>{' '}
            H <span className="text-ink">{formatPrice(shown.high)}</span>{' '}
            L <span className="text-ink">{formatPrice(shown.low)}</span>{' '}
            C <span className="text-ink">{formatPrice(shown.close)}</span>{' '}
            <span className={tone(pct)}>{formatPct(pct)}</span>
          </p>
        )}
      </div>
      <div className="flex min-h-0 flex-1">
        {drawingsEnabled && (
          <DrawingToolbar tool={tool} onTool={setTool} magnet={magnet} onMagnet={setMagnet}
            canDelete={selected} onDelete={() => { drawRef.current?.deleteSelected(); setSelected(false); }} />
        )}
        <div className="relative min-h-0 flex-1">
          <div ref={box} tabIndex={-1} className="absolute inset-0 outline-none" />
          {!bars && <div className="absolute inset-0 grid place-items-center"><Spinner /></div>}
          {bars && !bars.length && (
            <div className="absolute inset-0 grid place-items-center p-6 text-center">
              {error ? <ErrorText error={error} /> : <p className="text-[14px] text-muted">{interval && INTERVALS[interval] < 60 ? 'No trades recorded yet. Second candles fill in as trades stream.' : 'No chart data for this range.'}</p>}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
