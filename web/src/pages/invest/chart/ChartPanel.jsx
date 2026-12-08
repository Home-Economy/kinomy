// A Lightweight Charts price chart for one symbol: range buttons, candle
// interval (Auto or 5s ... 1W), chart style (candles, Heikin Ashi, line ...),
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
import './drawings/toolset.js';
import { TradeOverlay } from './trading/TradeOverlay.js';
import DrawingToolbar from './DrawingToolbar.jsx';
import StyleBar from './StyleBar.jsx';
import { styleOf } from './drawings/tools.js';
import IndicatorMenu from './IndicatorMenu.jsx';
import IntervalMenu from './IntervalMenu.jsx';
import ChartTypeMenu from './ChartTypeMenu.jsx';
import { INTERVALS } from './intervals.js';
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
const RANGE_STEP = { '1D': 300, '1W': 1800, '1M': 3600, '3M': 86400, '1Y': 86400, '5Y': 604800, ALL: 604800 };

/** Infer the candle interval from recent bars, ignoring overnight/weekend gaps. */
function barStep(bars, range) {
  let min = Infinity;
  const start = Math.max(1, bars.length - 30);
  for (let i = start; i < bars.length; i++) {
    const d = bars[i].time - bars[i - 1].time;
    if (d > 0 && d < min) min = d;
  }
  return Number.isFinite(min) ? min : (RANGE_STEP[range] ?? 60);
}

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

export default function ChartPanel({ familyId, symbol, range: rangeProp, onRangeChange, interval: intervalProp, onIntervalChange, chartType: typeProp, onChartTypeChange, indicators: indProp, onIndicatorsChange, drawingsEnabled = true, trade = null, showSymbol = false, className = '' }) {
  const { userId } = useAuth();
  const box = useRef(null);
  const chartRef = useRef(null);
  const candleRef = useRef(null);
  const volRef = useRef(null);
  const extraRef = useRef([]);
  const drawRef = useRef(null);
  const tradeRef = useRef(null);
  const retryDrawings = useRef(null);
  const liveBars = useRef([]); // the bars plus live updates, for the last candle
  const liveBarsByTime = useRef(new Map()); // O(1) lookup for crosshair moves
  const [rangeLocal, setRangeLocal] = useState('1D');
  const [indLocal, setIndLocal] = useState(['volume']);
  const range = rangeProp ?? rangeLocal;
  const indicators = indProp ?? indLocal;
  const setRange = onRangeChange ?? setRangeLocal;
  const setIndicators = onIndicatorsChange ?? setIndLocal;
  const [intervalLocal, setIntervalLocal] = useState(null);
  const interval = intervalProp !== undefined ? intervalProp : intervalLocal;
  const setInterval_ = onIntervalChange ?? setIntervalLocal;
  const [typeLocal, setTypeLocal] = useState('candles');
  const chartType = typeProp ?? typeLocal;
  const setChartType = onChartTypeChange ?? setTypeLocal;
  const [barsState, setBarsState] = useState(null); // { symbol, range, interval, data, error }
  const [legend, setLegend] = useState(null); // { key, bar }
  const [tool, setTool] = useState(null);
  const [magnet, setMagnet] = useState(false);
  const [selectedId, setSelectedId] = useState(null);
  const [hidden, setHidden] = useState(false);
  const [lockedAll, setLockedAll] = useState(false);
  const [mgr, setMgr] = useState(null); // the drawing manager, for rendering the toolbar and style bar
  const [, setTick] = useState(0); // re-render after edits (undo state, style bar position)
  const [drawingSaveFailed, setDrawingSaveFailed] = useState(false);
  const live = usePrice(familyId, symbol);

  const isCurrentBars = barsState?.symbol === symbol && barsState?.range === range && barsState?.interval === interval;
  const bars = isCurrentBars ? barsState.data : null;
  const error = isCurrentBars ? barsState.error : null;
  const viewKey = `${symbol}:${range}:${interval ?? ''}`;
  const viewKeyRef = useRef(viewKey);
  useEffect(() => { viewKeyRef.current = viewKey; }, [viewKey]);

  const pickTool = (next) => {
    setTool(next);
    if (next) box.current?.focus({ preventScroll: true });
  };

  // The chart, rebuilt when the chart style changes (the trade overlay and
  // drawings attach to the price series).
  useEffect(() => {
    const chart = createChart(box.current, THEME);
    const candle = addPriceSeries(chart, chartType);
    chartRef.current = chart;
    candleRef.current = candle;
    // Before the drawing tools, so its pointer handlers run first.
    tradeRef.current = new TradeOverlay({ chart, series: candle, container: box.current });
    chart.subscribeCrosshairMove((p) => {
      // The legend shows the real OHLC bar, whatever the style draws.
      const bar = p?.time != null && p.seriesData?.get(candle) ? (liveBarsByTime.current.get(p.time) ?? null) : null;
      setLegend(bar ? { key: viewKeyRef.current, bar } : null);
    });
    const ro = new ResizeObserver(() => {
      if (drawRef.current?.selectedId) setTick((n) => n + 1);
    });
    ro.observe(box.current);
    return () => {
      ro.disconnect();
      tradeRef.current?.destroy();
      tradeRef.current = null;
      chart.remove();
      chartRef.current = null;
      candleRef.current = null;
      volRef.current = null;
      extraRef.current = [];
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
    setSelectedId(null);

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
      onToolPick: (t) => setTool(t),
      onSelect: (id) => { if (alive) setSelectedId(id); },
      onChange: (drawings) => {
        if (alive) setTick((n) => n + 1);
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
    // Sync current chart bars immediately so saved drawings render right away.
    m.setBars(liveBars.current);

    drawRef.current = m;
    setMgr(m);
    // Keep the style bar over the drawing while the chart scrolls.
    const onRange = () => { if (alive && m.selectedId) setTick((n) => n + 1); };
    chartRef.current.timeScale().subscribeVisibleLogicalRangeChange(onRange);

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
      chartRef.current?.timeScale().unsubscribeVisibleLogicalRangeChange(onRange);
      if (saveTimer) flush();
      m.destroy();
      setMgr(null);
      setSelectedId(null);
      drawRef.current = null;
      retryDrawings.current = null;
    };
  }, [symbol, drawingsEnabled, userId, chartType]);

  useEffect(() => {
    drawRef.current?.setTool(tool);
    tradeRef.current?.setDisabled(Boolean(tool));
  }, [tool, mgr]);
  useEffect(() => { drawRef.current?.setMagnet(magnet); }, [magnet, mgr]);
  useEffect(() => { drawRef.current?.setHidden(hidden); }, [hidden, mgr]);
  useEffect(() => { drawRef.current?.setLockedAll(lockedAll); }, [lockedAll, mgr]);

  // Clear live state whenever the symbol or range changes so a live tick from
  // the new symbol can never mutate the previous symbol's candles.
  useEffect(() => {
    let alive = true;
    liveBars.current = [];
    liveBarsByTime.current = new Map();
    if (candleRef.current) candleRef.current.setData([]);
    fetchBars(familyId, symbol, range, interval)
      .then((b) => { if (alive) setBarsState({ symbol, range, interval, data: b, error: null }); })
      .catch((err) => { if (alive) setBarsState({ symbol, range, interval, data: [], error: err }); });
    return () => { alive = false; };
  }, [familyId, symbol, range, interval]);

  // Seconds on the time axis for sub-minute candles.
  useEffect(() => {
    chartRef.current?.applyOptions({ timeScale: { secondsVisible: Boolean(interval && INTERVALS[interval] < 60) } });
  }, [interval, chartType]);

  // Candles when bars load (resets zoom/scroll only on symbol/range change, not indicator toggles).
  useEffect(() => {
    const chart = chartRef.current;
    if (!chart || !bars) return;
    liveBars.current = bars.slice();
    liveBarsByTime.current = new Map(liveBars.current.map((b) => [b.time, b]));
    candleRef.current.setData(seriesData(bars, chartType));
    const refClose = bars.at(-1)?.close;
    const precision = refClose != null && refClose < 1 ? 6 : 2;
    candleRef.current.applyOptions({
      priceFormat: { type: 'price', precision, minMove: precision === 6 ? 0.000001 : 0.01 },
    });
    drawRef.current?.setBars(liveBars.current);
    tradeRef.current?.setBars(liveBars.current);
    if (bars.length) chart.timeScale().fitContent();
  }, [bars, chartType]);

  // Indicators whenever bars load or the indicator selection changes (preserves zoom/scroll and live candles).
  useEffect(() => {
    const chart = chartRef.current;
    if (!chart || !bars) return;
    const src = liveBars.current.length ? liveBars.current : bars;
    for (const s of extraRef.current) {
      try { chart.removeSeries(s); } catch { /* already gone */ }
    }
    extraRef.current = [];
    volRef.current = null;
    while (chart.panes().length > 1) {
      try { chart.removePane(chart.panes().length - 1); } catch { break; }
    }
    if (!src.length) return;
    const add = (type, opts, pane = 0) => {
      const s = chart.addSeries(type, { priceLineVisible: false, lastValueVisible: false, ...opts }, pane);
      extraRef.current.push(s);
      return s;
    };
    if (indicators.includes('volume')) {
      const v = add(HistogramSeries, { priceScaleId: 'vol', priceFormat: { type: 'volume' } });
      v.priceScale().applyOptions({ scaleMargins: { top: 0.8, bottom: 0 } });
      v.setData(volume(src, 'rgba(52,211,153,0.35)', 'rgba(248,113,113,0.35)'));
      volRef.current = v;
    }
    for (const [id, [color, fn]] of Object.entries(OVERLAYS)) {
      if (indicators.includes(id)) add(LineSeries, { color, lineWidth: 1.5 }).setData(fn(src));
    }
    let pane = 1;
    if (indicators.includes('rsi')) {
      const r = add(LineSeries, { color: '#7b9bff', lineWidth: 1.5, lastValueVisible: true }, pane);
      r.setData(rsi(src));
      r.createPriceLine({ price: 70, color: '#98a0b3', lineStyle: 2, lineWidth: 1, axisLabelVisible: false });
      r.createPriceLine({ price: 30, color: '#98a0b3', lineStyle: 2, lineWidth: 1, axisLabelVisible: false });
      pane += 1;
    }
    if (indicators.includes('macd')) {
      const m = macd(src);
      add(HistogramSeries, {}, pane).setData(m.histogram.map((p) => ({ ...p, color: p.value >= 0 ? 'rgba(52,211,153,0.5)' : 'rgba(248,113,113,0.5)' })));
      add(LineSeries, { color: '#7b9bff', lineWidth: 1.5 }, pane).setData(m.macd);
      add(LineSeries, { color: '#d9833f', lineWidth: 1.5 }, pane).setData(m.signal);
    }
    const panes = chart.panes();
    for (let i = 1; i < panes.length; i++) panes[i].setHeight(110);
  }, [bars, indicators, chartType]);

  // The live price moves the last candle (or starts a new one).
  useEffect(() => {
    const lb = liveBars.current;
    if (!bars?.length || !live?.price || !lb.length || !candleRef.current) return;
    const price = Number(live.price);
    const t = Math.floor(Date.parse(live.time) / 1000);
    if (!Number.isFinite(price) || !Number.isFinite(t)) return;
    const last = lb.at(-1);
    const step = interval ? INTERVALS[interval] : barStep(lb, range);
    if (t < last.time) return;
    // A fixed interval lines buckets up with the server's (weeks excepted).
    const bucket = interval && step < 7 * 86400
      ? Math.floor(t / step) * step
      : last.time + Math.floor((t - last.time) / step) * step;
    if (bucket < last.time) return;
    const bar = bucket === last.time
      ? { ...last, high: Math.max(last.high, price), low: Math.min(last.low, price), close: price }
      : { time: bucket, open: last.close, high: Math.max(last.close, price), low: Math.min(last.close, price), close: price, volume: 0 };
    if (bucket === last.time) lb[lb.length - 1] = bar;
    else lb.push(bar);
    liveBarsByTime.current.set(bar.time, bar);
    try {
      candleRef.current.update(seriesPoint(lb, chartType));
      if (volRef.current) {
        volRef.current.update({
          time: bar.time,
          value: bar.volume,
          color: bar.close >= bar.open ? 'rgba(52,211,153,0.35)' : 'rgba(248,113,113,0.35)',
        });
      }
    } catch { /* an out-of-order update is ignored */ }
  }, [live, bars, range, interval, chartType]);

  // The trade overlay follows the desk's orders, the ticket's draft and the price.
  useEffect(() => {
    tradeRef.current?.setState({
      plan: trade?.plan ?? null, live: trade?.live ?? null, orders: trade?.orders ?? [],
      last: live?.price ?? null, handlers: trade?.handlers ?? {},
    });
  }, [trade, live, chartType]);

  const m = mgr;
  const selectedDrawing = selectedId && m ? m.selected() : null;
  const chartWidth = m ? m.chart.timeScale().width() : 0;
  // The selected drawing's prices, labelled on the price axis.
  const selPoints = selectedDrawing?.points;
  const selColor = selectedDrawing ? styleOf(selectedDrawing).color : null;
  useEffect(() => {
    const series = candleRef.current;
    if (!series || !selPoints || selPoints.length > 4) return undefined;
    const lines = selPoints.map((p) => series.createPriceLine({
      price: p.price, color: selColor, lineVisible: false, axisLabelVisible: true, title: '',
    }));
    return () => lines.forEach((l) => { try { series.removePriceLine(l); } catch { /* chart gone */ } });
  }, [selPoints, selColor, chartType]);

  const first = bars?.[0];
  const lastBar = bars?.at(-1) ?? null;
  const liveBar = useMemo(() => {
    if (!lastBar || !live?.price) return lastBar;
    const price = Number(live.price);
    if (!Number.isFinite(price)) return lastBar;
    return {
      ...lastBar,
      high: Math.max(lastBar.high, price),
      low: Math.min(lastBar.low, price),
      close: price,
    };
  }, [lastBar, live]);
  const curLegend = legend?.key === viewKey ? legend.bar : null;
  const shown = curLegend ?? liveBar;
  const pct = useMemo(() => (shown && first ? changePct(shown.close, first.open) : null), [shown, first]);

  return (
    <div className={`flex h-full min-h-0 flex-col overflow-hidden rounded-tile bg-surface ring-1 ring-inset ring-edge ${className}`}>
      <div className="flex flex-wrap items-center gap-1 border-b border-divider px-2 py-1.5">
        {showSymbol && (
          <span className="mr-1 rounded-md bg-surface-2 px-2 py-1 text-[12px] font-bold tracking-tight text-ink">
            {symbol}
          </span>
        )}
        <div className="flex gap-0.5" role="radiogroup" aria-label="Chart range">
          {RANGES.map((r) => (
            <button key={r} type="button" role="radio" aria-checked={!interval && range === r} onClick={() => { setRange(r); if (interval) setInterval_(null); }}
              className={`h-8 rounded-lg px-2 text-[13px] font-semibold ${!interval && range === r ? 'bg-surface-2 text-ink' : 'text-muted hover:text-ink'}`}>
              {r}
            </button>
          ))}
        </div>
        <span className="mx-0.5 h-5 w-px bg-divider" />
        <IntervalMenu value={interval} onChange={setInterval_} />
        <ChartTypeMenu value={chartType} onChange={setChartType} />
        <IndicatorMenu value={indicators} onChange={setIndicators} />
        {drawingSaveFailed && (
          <button type="button" className="rounded-lg px-2 py-1 text-sm text-loss hover:bg-loss/10"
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
          <DrawingToolbar tool={tool} onTool={pickTool} magnet={magnet} onMagnet={setMagnet}
            locked={lockedAll} onLocked={setLockedAll} hidden={hidden} onHidden={setHidden}
            canUndo={Boolean(m?.canUndo())} canRedo={Boolean(m?.canRedo())}
            onUndo={() => m?.undo()} onRedo={() => m?.redo()}
            canDeleteAll={Boolean(m?.drawings.length) && !hidden} onDeleteAll={() => m?.deleteAll()} />
        )}
        <div className="relative min-h-0 flex-1">
          <div ref={box} tabIndex={-1} className="absolute inset-0 outline-none" />
          {selectedDrawing && (
            <StyleBar drawing={selectedDrawing} style={styleOf(selectedDrawing)} anchor={m.selectionAnchor()}
              bounds={{ width: chartWidth }}
              onStyle={(patch) => m.setStyle(selectedDrawing.id, patch)}
              onDelete={() => m.deleteSelected()} />
          )}
          {!bars && <div className="absolute inset-0 grid place-items-center bg-surface/60 backdrop-blur-[1px]"><Spinner /></div>}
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
