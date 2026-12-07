// Drawing tools on a Lightweight Charts candlestick series.
//
// One ISeriesPrimitive (DrawingsPrimitive) renders every drawing; the shape
// modules know how to draw and hit-test themselves. Drawings are stored as
// [{id, type, points: [{time, price}], style}], with time in unix seconds,
// so they survive range changes; x positions come from the bars (by logical
// index, interpolated between and beyond bars). A drawing saved without a
// style gets the defaults.
//
// Placing: a shape takes a fixed number of clicks (points: n), clicks until a
// double-click or Enter ('multi'), or a press-and-drag stroke ('free').
// Editing: click a drawing to select it, drag it or its handles, Delete
// removes it, ⌘/Ctrl+Z undoes and ⇧⌘Z / Ctrl+Y redoes. Magnet snaps to the
// nearest bar's open/high/low/close. Locked drawings select but don't move.
import { TrendLine } from './TrendLine.js';
import { HorizontalLine } from './HorizontalLine.js';
import { Ray } from './Ray.js';
import { Rectangle } from './Rectangle.js';
import { FibRetracement } from './FibRetracement.js';
import { logicalForTime, timeForLogical } from './geometry.js';

const BUILT_IN = [TrendLine, HorizontalLine, Ray, Rectangle, FibRetracement];
export const SHAPES = Object.fromEntries(BUILT_IN.map((s) => [s.type, s]));

/** Adds shape modules to the registry. */
export function registerShapes(list) {
  for (const s of list) SHAPES[s.type] = s;
}

export const DEFAULT_STYLE = { color: '#7b9bff', width: 1.5, dash: 'solid', fill: 0.12, text: '', locked: false };
export const styleOf = (d) => ({ ...DEFAULT_STYLE, ...SHAPES[d.type]?.defaults, ...d.style });
const DASH = { solid: [], dashed: [6, 4], dotted: [1.5, 3] };

const TOL = 6;
const HISTORY = 100;
const newId = () => crypto.randomUUID().slice(0, 8);

// Shortcuts, as on TradingView.
const KEYS = { t: 'trend', h: 'hline', f: 'fib' };

class DrawingsPrimitive {
  constructor(manager) {
    this.m = manager;
    const renderer = {
      draw: (target) => target.useMediaCoordinateSpace(({ context }) => this.m.drawAll(context)),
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

/** Ramer–Douglas–Peucker over pixel points; returns the indexes kept. */
function simplify(pts, eps) {
  if (pts.length < 3) return pts.map((_, i) => i);
  const keep = new Set([0, pts.length - 1]);
  const stack = [[0, pts.length - 1]];
  while (stack.length) {
    const [s, e] = stack.pop();
    let best = -1;
    let bestD = eps;
    const a = pts[s];
    const b = pts[e];
    const len = Math.hypot(b.x - a.x, b.y - a.y) || 1;
    for (let i = s + 1; i < e; i++) {
      const d = Math.abs((b.x - a.x) * (a.y - pts[i].y) - (a.x - pts[i].x) * (b.y - a.y)) / len;
      if (d > bestD) { best = i; bestD = d; }
    }
    if (best > 0) {
      keep.add(best);
      stack.push([s, best], [best, e]);
    }
  }
  return [...keep].sort((x, y) => x - y);
}

export class DrawingManager {
  constructor({ chart, series, container, onChange, onToolDone, onSelect, onToolPick }) {
    this.chart = chart;
    this.series = series;
    this.container = container;
    this.onChange = onChange;
    this.onToolDone = onToolDone;
    this.onSelect = onSelect;
    this.onToolPick = onToolPick;
    this.bars = [];
    this.drawings = [];
    this.tool = null;
    this.magnet = false;
    this.hidden = false;
    this.lockedAll = false;
    this.selectedId = null;
    this.pending = null; // a drawing being placed
    this.drag = null; // { id, handle (index or -1 for body), start: {time, price}, original }
    this.history = ['[]'];
    this.at = 0;
    this.requestUpdate = () => {};
    this.primitive = new DrawingsPrimitive(this);
    series.attachPrimitive(this.primitive);

    this.onPointerDown = this.onPointerDown.bind(this);
    this.onPointerMove = this.onPointerMove.bind(this);
    this.onPointerUp = this.onPointerUp.bind(this);
    this.onPointerCancel = this.onPointerCancel.bind(this);
    this.onDoubleClick = this.onDoubleClick.bind(this);
    this.onKeyDown = this.onKeyDown.bind(this);
    this.onWindowEscape = this.onWindowEscape.bind(this);
    container.addEventListener('pointerdown', this.onPointerDown, true);
    container.addEventListener('pointermove', this.onPointerMove, true);
    container.addEventListener('dblclick', this.onDoubleClick, true);
    window.addEventListener('pointerup', this.onPointerUp, true);
    window.addEventListener('pointercancel', this.onPointerCancel, true);
    window.addEventListener('blur', this.onPointerCancel);
    container.addEventListener('keydown', this.onKeyDown);
    window.addEventListener('keydown', this.onWindowEscape);
  }

  destroy() {
    if (this.destroyed) return;
    this.destroyed = true;
    this.onPointerCancel();
    this.container.removeEventListener('pointerdown', this.onPointerDown, true);
    this.container.removeEventListener('pointermove', this.onPointerMove, true);
    this.container.removeEventListener('dblclick', this.onDoubleClick, true);
    window.removeEventListener('pointerup', this.onPointerUp, true);
    window.removeEventListener('pointercancel', this.onPointerCancel, true);
    window.removeEventListener('blur', this.onPointerCancel);
    this.container.removeEventListener('keydown', this.onKeyDown);
    window.removeEventListener('keydown', this.onWindowEscape);
    try {
      this.series.detachPrimitive(this.primitive);
    } catch { /* the chart was already removed */ }
  }

  mainPaneHeight() {
    try {
      const h = this.chart.panes?.()[0]?.getHeight?.();
      if (Number.isFinite(h) && h > 0) return h;
    } catch { /* fall back */ }
    return this.container.clientHeight;
  }

  onPointerCancel() {
    let unfroze = false;
    if (this.drag) {
      const d = this.drawings.find((x2) => x2.id === this.drag.id);
      if (d && this.drag.original) d.points = this.drag.original;
      this.drag = null;
      unfroze = true;
    }
    if (this.pending && SHAPES[this.pending.type]?.points === 'free') {
      this.pending = null;
      unfroze = true;
    }
    if (unfroze) {
      try { this.freeze(false); } catch { /* chart gone */ }
      this.requestUpdate();
    }
  }

  onWindowEscape(e) {
    if (e.key !== 'Escape') return;
    if (e.target?.closest?.('input, textarea')) return;
    if (!this.tool && !this.pending) return;
    const inPath = this.pending && SHAPES[this.pending.type]?.points === 'multi';
    if (inPath && this.pending.points.length > 2) {
      this.endPath();
      return;
    }
    this.setTool(null);
    this.onToolDone?.();
  }

  setBars(bars) {
    this.bars = bars;
    this.requestUpdate();
  }

  setDrawings(drawings) {
    this.drawings = Array.isArray(drawings) ? drawings.filter((d) => SHAPES[d?.type] && Array.isArray(d.points)) : [];
    this.history = [JSON.stringify(this.drawings)];
    this.at = 0;
    this.select(null);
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

  setHidden(on) {
    this.hidden = on;
    if (on) this.select(null);
    this.requestUpdate();
  }

  setLockedAll(on) {
    this.lockedAll = on;
  }

  select(id) {
    if (this.selectedId === id) return;
    this.selectedId = id;
    this.onSelect?.(id);
  }

  selected() {
    return this.drawings.find((d) => d.id === this.selectedId) ?? null;
  }

  setStyle(id, patch) {
    const d = this.drawings.find((x) => x.id === id);
    if (!d) return;
    d.style = { ...d.style, ...patch };
    this.drawings = [...this.drawings];
    this.changed();
  }

  /** Top-centre of the selected drawing in CSS pixels, for the style bar. */
  selectionAnchor() {
    const d = this.selected();
    if (!d) return null;
    const pts = d.points.map((p) => this.toXY(p)).filter(Boolean);
    if (!pts.length) return null;
    const xs = pts.map((p) => p.x);
    const width = this.chart.timeScale().width();
    const x = Math.max(0, Math.min(width, (Math.min(...xs) + Math.max(...xs)) / 2));
    return { x, y: Math.min(...pts.map((p) => p.y)) };
  }

  deleteSelected() {
    if (!this.selectedId) return;
    this.drawings = this.drawings.filter((d) => d.id !== this.selectedId);
    this.select(null);
    this.changed();
  }

  deleteAll() {
    if (!this.drawings.length) return;
    this.drawings = [];
    this.select(null);
    this.changed();
  }

  changed() {
    const snap = JSON.stringify(this.drawings);
    if (snap !== this.history[this.at]) {
      this.history = [...this.history.slice(0, this.at + 1), snap].slice(-HISTORY);
      this.at = this.history.length - 1;
    }
    this.requestUpdate();
    this.onChange?.(this.drawings);
  }

  canUndo() { return this.at > 0; }
  canRedo() { return this.at < this.history.length - 1; }

  restore(at) {
    this.at = at;
    this.drawings = JSON.parse(this.history[at]);
    if (!this.selected()) this.select(null);
    this.requestUpdate();
    this.onChange?.(this.drawings);
  }

  undo() { if (this.canUndo()) this.restore(this.at - 1); }
  redo() { if (this.canRedo()) this.restore(this.at + 1); }

  // Coordinates ---------------------------------------------------------------------------

  logicalForTime(time) {
    return logicalForTime(this.bars, time);
  }

  timeForLogical(logical) {
    return timeForLogical(this.bars, logical);
  }

  toXY(p) {
    const logical = this.logicalForTime(p.time);
    if (logical == null) return null;
    const x = this.chart.timeScale().logicalToCoordinate(logical);
    const y = this.series.priceToCoordinate(p.price);
    return x == null || y == null ? null : { x, y };
  }

  fromXY(x, y) {
    if (!this.bars.length) return null;
    let logical = this.chart.timeScale().coordinateToLogical(x);
    let price = this.series.coordinateToPrice(y);
    if (logical == null || price == null || !Number.isFinite(price)) return null;
    if (this.magnet) {
      logical = Math.max(0, Math.min(this.bars.length - 1, Math.round(logical)));
      const bar = this.bars[logical];
      price = [bar.open, bar.high, bar.low, bar.close].reduce((best, v) => (Math.abs(v - price) < Math.abs(best - price) ? v : best));
    }
    const time = this.timeForLogical(logical);
    return time == null ? null : { time, price };
  }

  /** What a shape gets to draw and hit-test with. */
  ctx(d) {
    const style = styleOf(d);
    return {
      width: this.chart.timeScale().width(),
      height: this.container.clientHeight,
      color: style.color,
      style,
      selected: d.id === this.selectedId,
      raw: d.points,
      prices: d.points.map((p) => p.price),
      priceToY: (price) => this.series.priceToCoordinate(price),
      yToPrice: (y) => this.series.coordinateToPrice(y),
      barsBetween: (t1, t2) => {
        const a = this.logicalForTime(t1);
        const b = this.logicalForTime(t2);
        return a == null || b == null ? null : b - a;
      },
    };
  }

  // Rendering -------------------------------------------------------------------------------

  drawAll(ctx) {
    const all = this.hidden ? [] : this.drawings;
    for (const d of this.pending ? [...all, this.pending] : all) {
      const pts = d.points.map((p) => this.toXY(p));
      if (pts.some((p) => !p)) continue;
      const shape = SHAPES[d.type];
      const c = this.ctx(d);
      ctx.save();
      ctx.lineWidth = c.style.width;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.strokeStyle = c.color;
      ctx.fillStyle = c.color;
      ctx.setLineDash(DASH[c.style.dash] ?? []);
      if (c.selected) {
        ctx.shadowColor = c.color;
        ctx.shadowBlur = 6;
      }
      shape.draw(ctx, pts, c);
      ctx.restore();
      if ((c.selected || d === this.pending) && shape.points !== 'free') {
        ctx.save();
        ctx.lineWidth = 1.5;
        ctx.strokeStyle = c.color;
        ctx.fillStyle = '#0b0d14';
        for (const p of pts) {
          ctx.beginPath();
          ctx.arc(p.x, p.y, 4.5, 0, Math.PI * 2);
          ctx.fill();
          ctx.stroke();
        }
        ctx.restore();
      }
    }
  }

  // Interaction -------------------------------------------------------------------------------

  localXY(e) {
    const r = this.container.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  }

  hitTest(x, y) {
    if (this.hidden) return null;
    for (let i = this.drawings.length - 1; i >= 0; i--) {
      const d = this.drawings[i];
      const pts = d.points.map((p) => this.toXY(p));
      if (pts.some((p) => !p)) continue;
      const shape = SHAPES[d.type];
      const handle = shape.points === 'free' ? -1 : pts.findIndex((p) => Math.hypot(p.x - x, p.y - y) <= TOL);
      if (handle >= 0 && d.id === this.selectedId) return { d, handle };
      if (shape.hit(pts, x, y, TOL, this.ctx(d))) return { d, handle: handle >= 0 ? handle : -1 };
    }
    return null;
  }

  freeze(on) {
    this.chart.applyOptions({ handleScroll: !on, handleScale: !on });
  }

  finishPending() {
    const p = this.pending;
    if (!p) return;
    const shape = SHAPES[p.type];
    if (shape.create && p.points.length === 1) {
      p.points = shape.create(p.points[0], { shiftBars: (t, n) => this.timeForLogical(this.logicalForTime(t) + n) });
    }
    if (shape.points === 'free') {
      const xy = p.points.map((q) => this.toXY(q));
      if (xy.every(Boolean)) p.points = simplify(xy, 1.5).map((i) => p.points[i]).slice(0, 200);
    }
    this.pending = null;
    if (p.points.length >= (typeof shape.points === 'number' ? shape.points : 2)) {
      delete p.placed;
      this.drawings = [...this.drawings, p];
      this.select(p.id);
    }
    this.setTool(null);
    this.onToolDone?.();
    this.changed();
  }

  onPointerDown(e) {
    if (e.button !== 0) return;
    const { x, y } = this.localXY(e);
    if (x > this.chart.timeScale().width() || y > this.mainPaneHeight()) return; // on price scale or lower pane
    if (this.tool) {
      const p = this.fromXY(x, y);
      if (!p) return;
      e.stopPropagation();
      this.container.focus({ preventScroll: true });
      const shape = SHAPES[this.tool];
      if (shape.points === 'free') {
        this.pending = { id: newId(), type: this.tool, points: [p], style: {} };
        this.freeze(true);
        return;
      }
      if (!this.pending) {
        this.pending = { id: newId(), type: this.tool, points: [p], style: {} };
        if (shape.points !== 1) this.pending.points.push({ ...p });
      } else {
        this.pending.points[this.pending.points.length - 1] = p;
        if (shape.points === 'multi' || this.pending.points.length < shape.points) this.pending.points.push({ ...p });
      }
      if (shape.points !== 'multi' && this.pending.points.length === shape.points && (shape.points === 1 || this.pending.placed)) {
        this.finishPending();
      } else {
        this.pending.placed = true;
        this.requestUpdate();
      }
      return;
    }
    const hit = this.hitTest(x, y);
    if (!hit) {
      if (this.selectedId) {
        this.select(null);
        this.requestUpdate();
      }
      return; // let the chart pan
    }
    e.stopPropagation();
    this.container.focus({ preventScroll: true });
    this.select(hit.d.id);
    if (!this.lockedAll && !styleOf(hit.d).locked) {
      const start = this.fromXY(x, y);
      if (start) {
        this.drag = { id: hit.d.id, handle: hit.handle, start, startLogical: this.logicalForTime(start.time), original: hit.d.points.map((p) => ({ ...p })) };
        this.freeze(true);
      }
    }
    this.requestUpdate();
  }

  onPointerMove(e) {
    const { x, y } = this.localXY(e);
    if (this.pending && SHAPES[this.pending.type].points === 'free') {
      const p = this.fromXY(x, Math.min(y, this.mainPaneHeight()));
      const lastXY = this.toXY(this.pending.points.at(-1));
      if (p && (!lastXY || Math.hypot(lastXY.x - x, lastXY.y - y) > 2)) {
        this.pending.points.push(p);
        this.requestUpdate();
      }
      e.stopPropagation();
      return;
    }
    if (this.pending && this.pending.points.length > 1) {
      const p = this.fromXY(x, Math.min(y, this.mainPaneHeight()));
      if (p) {
        this.pending.points[this.pending.points.length - 1] = p;
        this.requestUpdate();
      }
      return;
    }
    if (!this.drag) return;
    e.stopPropagation();
    const p = this.fromXY(x, Math.min(y, this.mainPaneHeight()));
    if (!p || !this.drag.start) return;
    const d = this.drawings.find((x2) => x2.id === this.drag.id);
    if (!d) return;
    if (this.drag.handle >= 0) {
      d.points = d.points.map((q, i) => (i === this.drag.handle ? p : q));
    } else {
      const dp = p.price - this.drag.start.price;
      const curLogical = this.logicalForTime(p.time);
      const dLogical = curLogical != null && this.drag.startLogical != null ? curLogical - this.drag.startLogical : null;
      const dt = p.time - this.drag.start.time;
      d.points = this.drag.original.map((q) => {
        const ql = dLogical != null ? this.logicalForTime(q.time) : null;
        const nextTime = ql != null ? this.timeForLogical(ql + dLogical) : q.time + dt;
        return { time: nextTime ?? (q.time + dt), price: q.price + dp };
      });
    }
    this.requestUpdate();
  }

  onPointerUp() {
    if (this.pending && SHAPES[this.pending.type].points === 'free') {
      this.freeze(false);
      this.finishPending();
      return;
    }
    if (!this.drag) return;
    this.drag = null;
    this.freeze(false);
    this.drawings = [...this.drawings];
    this.changed();
  }

  /** Ends a path: drops the point that was following the pointer. */
  endPath() {
    this.pending.points = this.pending.points.slice(0, -1);
    this.finishPending();
  }

  onDoubleClick(e) {
    if (this.pending && SHAPES[this.pending.type].points === 'multi') {
      e.stopPropagation();
      // The double-click's second click added a point at the same spot; drop it too.
      this.pending.points = this.pending.points.slice(0, -1);
      this.endPath();
    }
  }

  onKeyDown(e) {
    const mod = e.metaKey || e.ctrlKey;
    if (e.target !== this.container && e.target?.closest?.('input, textarea')) return;
    if (mod && e.key.toLowerCase() === 'z') {
      e.preventDefault();
      if (e.shiftKey) this.redo(); else this.undo();
      return;
    }
    if (mod && e.key.toLowerCase() === 'y') {
      e.preventDefault();
      this.redo();
      return;
    }
    const letter = e.code?.startsWith('Key') ? e.code.slice(3).toLowerCase() : null;
    if (e.altKey && KEYS[letter]) {
      e.preventDefault();
      this.onToolPick?.(KEYS[letter]);
      return;
    }
    const inPath = this.pending && SHAPES[this.pending.type].points === 'multi';
    if (e.key === 'Enter' && inPath) {
      e.preventDefault();
      this.endPath();
      return;
    }
    if (e.key === 'Escape') {
      if (inPath && this.pending.points.length > 2) {
        this.endPath();
        return;
      }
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
