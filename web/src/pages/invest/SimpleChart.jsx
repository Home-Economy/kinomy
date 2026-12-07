// The Simple-mode chart: one smooth line for a symbol, green if it went up
// over the range and red if it went down, with a few range chips. Hovering
// reports the price under the cursor so the header can show it.
import { useEffect, useRef, useState } from 'react';
import { AreaSeries, ColorType, CrosshairMode, LineStyle, createChart } from 'lightweight-charts';
import { Spinner } from '../../components/ui.jsx';
import { fetchBars, usePrice } from '../../lib/market.js';

const RANGES = [['1D', '1D'], ['1W', '1W'], ['1M', '1M'], ['1Y', '1Y'], ['ALL', 'All']];
const GAIN = '#34d399';
const LOSS = '#f87171';

export default function SimpleChart({ familyId, symbol, onHover, onChange }) {
  const box = useRef(null);
  const chartRef = useRef(null);
  const seriesRef = useRef(null);
  const lastBar = useRef(null);
  const hoverRef = useRef(onHover);
  const [range, setRange] = useState('1D');
  const [bars, setBars] = useState(null);
  const live = usePrice(familyId, symbol);
  useEffect(() => { hoverRef.current = onHover; }, [onHover]);

  useEffect(() => {
    const chart = createChart(box.current, {
      layout: { background: { type: ColorType.Solid, color: 'transparent' }, textColor: '#98a0b3', attributionLogo: false, fontFamily: 'Inter, system-ui, sans-serif' },
      grid: { vertLines: { visible: false }, horzLines: { visible: false } },
      rightPriceScale: { visible: false },
      leftPriceScale: { visible: false },
      timeScale: { visible: false, borderVisible: false },
      crosshair: {
        mode: CrosshairMode.Magnet,
        vertLine: { color: '#98a0b3', width: 1, style: LineStyle.Dashed, labelVisible: false },
        horzLine: { visible: false, labelVisible: false },
      },
      handleScroll: false,
      handleScale: false,
      autoSize: true,
    });
    const series = chart.addSeries(AreaSeries, {
      lineWidth: 2.5, priceLineVisible: false, lastValueVisible: false, crosshairMarkerRadius: 5,
    });
    chart.subscribeCrosshairMove((p) => {
      const d = p?.seriesData?.get(series);
      hoverRef.current?.(d && d.value != null ? { price: d.value, time: p.time } : null);
    });
    chartRef.current = chart;
    seriesRef.current = series;
    return () => { chart.remove(); chartRef.current = null; seriesRef.current = null; };
  }, []);

  useEffect(() => {
    let alive = true;
    setBars(null); // eslint-disable-line react-hooks/set-state-in-effect
    fetchBars(familyId, symbol, range)
      .then((b) => { if (alive) setBars(b); })
      .catch(() => { if (alive) setBars([]); });
    return () => { alive = false; };
  }, [familyId, symbol, range]);

  useEffect(() => {
    const series = seriesRef.current;
    if (!series || !bars) return;
    const points = bars.map((b) => ({ time: b.time, value: b.close }));
    const up = points.length < 2 || points.at(-1).value >= points[0].value;
    const color = up ? GAIN : LOSS;
    series.applyOptions({
      lineColor: color, topColor: `${color}55`, bottomColor: `${color}00`,
      crosshairMarkerBackgroundColor: color, crosshairMarkerBorderColor: '#0b0d14',
    });
    series.setData(points);
    lastBar.current = points.at(-1) ?? null;
    chartRef.current?.timeScale().fitContent();
    onChange?.(points.length >= 2 ? { first: points[0].value, last: points.at(-1).value, range } : null);
  }, [bars]); // eslint-disable-line react-hooks/exhaustive-deps

  // The live price moves the end of the line.
  useEffect(() => {
    const series = seriesRef.current;
    const last = lastBar.current;
    const px = Number(live?.price);
    if (!series || !last || !Number.isFinite(px)) return;
    const t = live.time ? Math.floor(Date.parse(live.time) / 1000) : last.time;
    const point = { time: Math.max(t, last.time), value: px };
    try { series.update(point); lastBar.current = point; } catch { /* out-of-order tick */ }
  }, [live]);

  return (
    <div className="flex flex-col gap-3">
      <div className="relative h-[240px] sm:h-[300px]">
        <div ref={box} className="absolute inset-0" />
        {!bars && <div className="absolute inset-0 grid place-items-center"><Spinner /></div>}
        {bars?.length === 0 && <p className="absolute inset-0 grid place-items-center text-[14px] text-muted">No chart for this range yet.</p>}
      </div>
      <div className="flex justify-center gap-1" role="radiogroup" aria-label="Range">
        {RANGES.map(([id, label]) => (
          <button key={id} type="button" role="radio" aria-checked={range === id} onClick={() => setRange(id)}
            className={`h-9 min-w-12 rounded-full px-3 text-[14px] font-semibold transition ${range === id ? 'bg-surface-2 text-ink' : 'text-muted hover:text-ink'}`}>
            {label}
          </button>
        ))}
      </div>
    </div>
  );
}
