// A Lightweight Charts candlestick chart for one symbol: range buttons,
// indicators (overlays on the price pane, RSI/MACD in their own panes),
// volume, a live last candle, a crosshair legend, and drawing tools saved
// per symbol. Numbers here are for drawing only.
import { useAuth } from '@clerk/react';
import { useEffect, useMemo, useRef, useState } from 'react';
import { CandlestickSeries, ColorType, CrosshairMode, HistogramSeries, LineSeries, createChart } from 'lightweight-charts';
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

const GAIN = '#34d399';
const LOSS = '#f87171';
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

export default function ChartPanel({ familyId, symbol, range: rangeProp, onRangeChange, indicators: indProp, onIndicatorsChange, drawingsEnabled = true, trade = null, className = '' }) {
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
  const [rangeLocal, setRangeLocal] = useState('1D');
  const [indLocal, setIndLocal] = useState(['volume']);
  const range = rangeProp ?? rangeLocal;
  const indicators = indProp ?? indLocal;
  const setRange = onRangeChange ?? setRangeLocal;
  const setIndicators = onIndicatorsChange ?? setIndLocal;
  const [bars, setBars] = useState(null);
  const [error, setError] = useState(null);
  const [legend, setLegend] = useState(null);
  const [tool, setTool] = useState(null);
  const [magnet, setMagnet] = useState(false);
  const [selectedId, setSelectedId] = useState(null);
  const [hidden, setHidden] = useState(false);
  const [lockedAll, setLockedAll] = useState(false);
  const [mgr, setMgr] = useState(null); // the drawing manager, for rendering the toolbar and style bar
  const [, setTick] = useState(0); // re-render after edits (undo state, style bar position)
  const [drawingSaveFailed, setDrawingSaveFailed] = useState(false);
  const live = usePrice(familyId, symbol);

  // The chart, once per mount.
  useEffect(() => {
    const chart = createChart(box.current, THEME);
    const candle = chart.addSeries(CandlestickSeries, {
      upColor: GAIN, downColor: LOSS, borderUpColor: GAIN, borderDownColor: LOSS, wickUpColor: GAIN, wickDownColor: LOSS,
    });
    chartRef.current = chart;
    candleRef.current = candle;
    // Before the drawing tools, so its pointer handlers run first.
    tradeRef.current = new TradeOverlay({ chart, series: candle, container: box.current });
    chart.subscribeCrosshairMove((p) => {
      const d = p?.seriesData?.get(candle);
      setLegend(d && d.open != null ? d : null);
    });
    return () => {
      tradeRef.current?.destroy();
      tradeRef.current = null;
      chart.remove();
      chartRef.current = null;
      candleRef.current = null;
      volRef.current = null;
      extraRef.current = [];
    };
  }, []);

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
      drawRef.current = null;
      retryDrawings.current = null;
    };
  }, [symbol, drawingsEnabled, userId]);

  useEffect(() => { drawRef.current?.setTool(tool); }, [tool]);
  useEffect(() => { drawRef.current?.setMagnet(magnet); }, [magnet]);
  useEffect(() => { drawRef.current?.setHidden(hidden); }, [hidden, symbol]);
  useEffect(() => { drawRef.current?.setLockedAll(lockedAll); }, [lockedAll, symbol]);

  // Bars for the symbol and range.
  useEffect(() => {
    let alive = true;
    fetchBars(familyId, symbol, range)
      .then((b) => { if (alive) { setBars(b); setError(null); } })
      .catch((err) => { if (alive) { setBars([]); setError(err); } });
    return () => { alive = false; };
  }, [familyId, symbol, range]);

  // Candles and indicators whenever bars or the indicator list change.
  useEffect(() => {
    const chart = chartRef.current;
    if (!chart || !bars) return;
    liveBars.current = bars.slice();
    candleRef.current.setData(bars);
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
    tradeRef.current?.setBars(liveBars.current);
    chart.timeScale().fitContent();
  }, [bars, indicators]);

  // The live price moves the last candle (or starts a new one).
  useEffect(() => {
    const lb = liveBars.current;
    if (!live?.price || !lb.length || !candleRef.current) return;
    const price = Number(live.price);
    const t = Math.floor(Date.parse(live.time) / 1000);
    if (!Number.isFinite(price) || !Number.isFinite(t)) return;
    const last = lb.at(-1);
    const step = lb.length > 1 ? last.time - lb.at(-2).time : 60;
    if (t < last.time) return;
    const bucket = last.time + Math.floor((t - last.time) / step) * step;
    const bar = bucket === last.time
      ? { ...last, high: Math.max(last.high, price), low: Math.min(last.low, price), close: price }
      : { time: bucket, open: last.close, high: Math.max(last.close, price), low: Math.min(last.close, price), close: price, volume: 0 };
    try {
      candleRef.current.update(bar);
    } catch { /* an out-of-order update is ignored */ }
    if (bucket === last.time) lb[lb.length - 1] = bar;
    else lb.push(bar);
  }, [live, bars]);

  // The trade overlay follows the desk's orders, the ticket's draft and the price.
  useEffect(() => {
    tradeRef.current?.setState({
      plan: trade?.plan ?? null, live: trade?.live ?? null, orders: trade?.orders ?? [],
      last: live?.price ?? null, handlers: trade?.handlers ?? {},
    });
  }, [trade, live]);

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
  }, [selPoints, selColor]);

  const first = bars?.[0];
  const shown = legend ?? bars?.at(-1);
  const pct = useMemo(() => (shown && first ? changePct(shown.close, first.open) : null), [shown, first]);

  return (
    <div className={`flex h-full min-h-0 flex-col overflow-hidden rounded-tile bg-surface ${className}`}>
      <div className="flex flex-wrap items-center gap-1 border-b border-divider px-2 py-1.5">
        <div className="flex gap-0.5" role="radiogroup" aria-label="Chart range">
          {RANGES.map((r) => (
            <button key={r} type="button" role="radio" aria-checked={range === r} onClick={() => setRange(r)}
              className={`h-8 rounded-lg px-2.5 text-[13px] font-semibold ${range === r ? 'bg-surface-2 text-ink' : 'text-muted hover:text-ink'}`}>
              {r}
            </button>
          ))}
        </div>
        <span className="mx-1 h-5 w-px bg-divider" />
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
          {!bars && <div className="absolute inset-0 grid place-items-center"><Spinner /></div>}
          {bars && !bars.length && (
            <div className="absolute inset-0 grid place-items-center p-6 text-center">
              {error ? <ErrorText error={error} /> : <p className="text-[14px] text-muted">No chart data for this range.</p>}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
