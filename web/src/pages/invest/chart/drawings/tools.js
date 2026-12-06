// Drawing tools on a Lightweight Charts candlestick series.
//
// One ISeriesPrimitive (DrawingsPrimitive) renders every drawing; the shape
// modules know how to draw and hit-test themselves. Drawings are stored as
// [{id, type, points: [{time, price}], style}], with time in unix seconds,
// so they survive range changes; x positions come from the bars (by logical
// index, interpolated between and beyond bars).
//
// Interactions: pick a tool, click to place each point (a line follows the
// pointer until the last click); click a drawing to select it, drag it or
// its handles to move them, Backspace/Delete removes it. Magnet snaps to the
// nearest bar's open/high/low/close.
import { TrendLine } from './TrendLine.js';
import { HorizontalLine } from './HorizontalLine.js';
import { Ray } from './Ray.js';
import { themeColors } from '../../../../lib/themeColors.js';
import { Rectangle } from './Rectangle.js';
import { FibRetracement } from './FibRetracement.js';

export const SHAPES = Object.fromEntries([TrendLine, HorizontalLine, Ray, Rectangle, FibRetracement].map((s) => [s.type, s]));
export const TOOL_TYPES = Object.keys(SHAPES);

const TOL = 6;
// Read from the theme when a drawing manager is made (see DrawingManager).
let T = themeColors();
let COLOR = T['accent-text'];
let SELECTED = T.ink;
const newId = () => crypto.randomUUID().slice(0, 8);

class DrawingsPrimitive {
  constructor(manager) {
    this.m = manager;
    const renderer = {
      draw: (target) => target.useMediaCoordinateScope(({ context }) => this.m.drawAll(context)),
    };
    this.views = [{ renderer: () => renderer }];
  }

  attached({ requestUpdate }) {
    this.m.requestUpdate = requestUpdate;
  }

  detached() {
    this.m.requestUpdate = () => {};
  }

  updateAllViews() {}

  paneViews() {
    return this.views;
  }
}

export class DrawingManager {
  constructor({ chart, series, container, onChange, onToolDone }) {
    T = themeColors();
    COLOR = T['accent-text'];
    SELECTED = T.ink;
    this.chart = chart;
    this.series = series;
    this.container = container;
    this.onChange = onChange;
    this.onToolDone = onToolDone;
    this.bars = [];
    this.drawings = [];
    this.tool = null;
    this.magnet = false;
    this.selectedId = null;
    this.pending = null; // a drawing being placed
    this.drag = null; // { id, handle (index or -1 for body), start: {x, y}, original }
    this.requestUpdate = () => {};
    this.primitive = new DrawingsPrimitive(this);
    series.attachPrimitive(this.primitive);

    this.onPointerDown = this.onPointerDown.bind(this);
    this.onPointerMove = this.onPointerMove.bind(this);
    this.onPointerUp = this.onPointerUp.bind(this);
    this.onKeyDown = this.onKeyDown.bind(this);
    container.addEventListener('pointerdown', this.onPointerDown, true);
    container.addEventListener('pointermove', this.onPointerMove, true);
    window.addEventListener('pointerup', this.onPointerUp, true);
    container.addEventListener('keydown', this.onKeyDown);
  }

  destroy() {
    if (this.destroyed) return;
    this.destroyed = true;
    this.container.removeEventListener('pointerdown', this.onPointerDown, true);
    this.container.removeEventListener('pointermove', this.onPointerMove, true);
    window.removeEventListener('pointerup', this.onPointerUp, true);
    this.container.removeEventListener('keydown', this.onKeyDown);
    try {
      this.series.detachPrimitive(this.primitive);
    } catch { /* the chart was already removed */ }
  }

  setBars(bars) {
    this.bars = bars;
    this.requestUpdate();
  }

  setDrawings(drawings) {
    this.drawings = Array.isArray(drawings) ? drawings.filter((d) => SHAPES[d?.type] && Array.isArray(d.points)) : [];
    this.selectedId = null;
    this.requestUpdate();
  }

  setTool(tool) {
    this.tool = tool;
    this.pending = null;
    this.container.style.cursor = tool ? 'crosshair' : '';
    this.requestUpdate();
  }

  setMagnet(on) {
    this.magnet = on;
  }

  deleteSelected() {
    if (!this.selectedId) return;
    this.drawings = this.drawings.filter((d) => d.id !== this.selectedId);
    this.selectedId = null;
    this.changed();
  }

  changed() {
    this.requestUpdate();
    this.onChange?.(this.drawings);
  }

  // Coordinates ---------------------------------------------------------------------------

  logicalForTime(time) {
    const b = this.bars;
    if (!b.length) return null;
    if (b.length === 1) return 0;
    const step = (i) => b[Math.min(i + 1, b.length - 1)].time - b[Math.max(i, 0) === b.length - 1 ? i - 1 : i].time || 1;
    if (time <= b[0].time) return (time - b[0].time) / (b[1].time - b[0].time || 1);
    const last = b.length - 1;
    if (time >= b[last].time) return last + (time - b[last].time) / (b[last].time - b[last - 1].time || 1);
    let lo = 0;
    let hi = last;
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1;
      if (b[mid].time <= time) lo = mid; else hi = mid;
    }
    return lo + (time - b[lo].time) / step(lo);
  }

  timeForLogical(logical) {
    const b = this.bars;
    if (!b.length) return null;
    if (b.length === 1) return b[0].time;
    const last = b.length - 1;
    if (logical <= 0) return Math.round(b[0].time + logical * (b[1].time - b[0].time));
    if (logical >= last) return Math.round(b[last].time + (logical - last) * (b[last].time - b[last - 1].time));
    const i = Math.floor(logical);
    return Math.round(b[i].time + (logical - i) * (b[i + 1].time - b[i].time));
  }

  toXY(p) {
    const logical = this.logicalForTime(p.time);
    if (logical == null) return null;
    const x = this.chart.timeScale().logicalToCoordinate(logical);
    const y = this.series.priceToCoordinate(p.price);
    return x == null || y == null ? null : { x, y };
  }

  fromXY(x, y) {
    let logical = this.chart.timeScale().coordinateToLogical(x);
    let price = this.series.coordinateToPrice(y);
    if (logical == null || price == null) return null;
    if (this.magnet && this.bars.length) {
      logical = Math.max(0, Math.min(this.bars.length - 1, Math.round(logical)));
      const bar = this.bars[logical];
      price = [bar.open, bar.high, bar.low, bar.close].reduce((best, v) => (Math.abs(v - price) < Math.abs(best - price) ? v : best));
    }
    return { time: this.timeForLogical(logical), price };
  }

  ctx(d) {
    return {
      width: this.chart.timeScale().width(),
      color: d.id === this.selectedId ? SELECTED : d.style?.color || COLOR,
      prices: d.points.map((p) => p.price),
      priceToY: (price) => this.series.priceToCoordinate(price),
    };
  }

  // Rendering -------------------------------------------------------------------------------

  drawAll(ctx) {
    const all = this.pending ? [...this.drawings, this.pending] : this.drawings;
    for (const d of all) {
      const pts = d.points.map((p) => this.toXY(p));
      if (pts.some((p) => !p)) continue;
      const shape = SHAPES[d.type];
      const c = this.ctx(d);
      ctx.save();
      ctx.lineWidth = d.style?.width || 1.5;
      ctx.strokeStyle = c.color;
      shape.draw(ctx, pts, c);
      if (d.id === this.selectedId || d === this.pending) {
        ctx.fillStyle = T.bg;
        for (const p of pts) {
          ctx.beginPath();
          ctx.arc(p.x, p.y, 4, 0, Math.PI * 2);
          ctx.fill();
          ctx.stroke();
        }
      }
      ctx.restore();
    }
  }

  // Interaction -------------------------------------------------------------------------------

  localXY(e) {
    const r = this.container.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  }

  hitTest(x, y) {
    for (let i = this.drawings.length - 1; i >= 0; i--) {
      const d = this.drawings[i];
      const pts = d.points.map((p) => this.toXY(p));
      if (pts.some((p) => !p)) continue;
      const handle = pts.findIndex((p) => Math.hypot(p.x - x, p.y - y) <= TOL);
      if (handle >= 0 && d.id === this.selectedId) return { d, handle };
      if (SHAPES[d.type].hit(pts, x, y, TOL, this.ctx(d))) return { d, handle: handle >= 0 ? handle : -1 };
    }
    return null;
  }

  freeze(on) {
    this.chart.applyOptions({ handleScroll: !on, handleScale: !on });
  }

  onPointerDown(e) {
    if (e.button !== 0) return;
    const { x, y } = this.localXY(e);
    if (x > this.chart.timeScale().width()) return; // on the price scale
    if (this.tool) {
      const p = this.fromXY(x, y);
      if (!p) return;
      e.stopPropagation();
      const shape = SHAPES[this.tool];
      if (!this.pending) {
        this.pending = { id: newId(), type: this.tool, points: [p], style: { color: COLOR } };
        if (shape.points > 1) this.pending.points.push({ ...p });
      } else {
        this.pending.points[this.pending.points.length - 1] = p;
        if (this.pending.points.length < shape.points) this.pending.points.push({ ...p });
      }
      if (this.pending.points.length === shape.points && (shape.points === 1 || this.pending.placed)) {
        this.drawings = [...this.drawings, this.pending];
        this.selectedId = this.pending.id;
        this.pending = null;
        this.setTool(null);
        this.onToolDone?.();
        this.changed();
      } else {
        this.pending.placed = true;
        this.requestUpdate();
      }
      return;
    }
    const hit = this.hitTest(x, y);
    if (!hit) {
      if (this.selectedId) {
        this.selectedId = null;
        this.requestUpdate();
      }
      return; // let the chart pan
    }
    e.stopPropagation();
    this.container.focus({ preventScroll: true });
    this.selectedId = hit.d.id;
    this.drag = { id: hit.d.id, handle: hit.handle, start: this.fromXY(x, y), original: hit.d.points.map((p) => ({ ...p })) };
    this.freeze(true);
    this.requestUpdate();
  }

  onPointerMove(e) {
    const { x, y } = this.localXY(e);
    if (this.pending && this.pending.points.length > 1) {
      const p = this.fromXY(x, y);
      if (p) {
        this.pending.points[this.pending.points.length - 1] = p;
        this.requestUpdate();
      }
      return;
    }
    if (!this.drag) return;
    e.stopPropagation();
    const p = this.fromXY(x, y);
    if (!p || !this.drag.start) return;
    const d = this.drawings.find((x2) => x2.id === this.drag.id);
    if (!d) return;
    if (this.drag.handle >= 0) {
      d.points = d.points.map((q, i) => (i === this.drag.handle ? p : q));
    } else {
      const dt = p.time - this.drag.start.time;
      const dp = p.price - this.drag.start.price;
      d.points = this.drag.original.map((q) => ({ time: q.time + dt, price: q.price + dp }));
    }
    this.requestUpdate();
  }

  onPointerUp() {
    if (!this.drag) return;
    this.drag = null;
    this.freeze(false);
    this.drawings = [...this.drawings];
    this.changed();
  }

  onKeyDown(e) {
    if (e.key === 'Escape') {
      this.setTool(null);
      this.onToolDone?.();
      return;
    }
    if ((e.key === 'Backspace' || e.key === 'Delete') && this.selectedId) {
      e.preventDefault();
      this.deleteSelected();
    }
  }
}
