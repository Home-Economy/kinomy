// Trading on the chart, drawn over the candles as one series primitive:
//
//  - the draft box: the order the ticket is drafting (its plan) with exits;
//    dragging the target, stop or entry updates the ticket as you drag;
//  - the live box: the open position and its exits; dragging a line moves the
//    real exit when you let go; with the box selected, dashed lines offer an
//    exit that isn't set yet, and × removes one that is;
//  - open limit/stop orders: a line with a label (or a box when the order
//    carries exits); drag to move it, × to cancel.
//
// Pointer handlers run in the capture phase before the drawing tools' and
// stop the event when they take it.
import { GAIN, LOSS, boxLabels, drawPositionBox, hitPositionBox, pill } from './positionBox.js';
import { logicalForTime } from '../drawings/geometry.js';

const TOL = 6;
const ACCENT = '#7b9bff';
const SIDE = { buy: 'Buy', sell: 'Sell', short: 'Short', cover: 'Cover' };
export const priceText = (n) => (Number.isFinite(n) && n > 0 ? String(Number(n.toFixed(n < 1 ? 6 : 2))) : null);
const num = (s) => (s == null || s === '' ? null : Number(s));
const fmt = (p) => (Math.abs(p) >= 1 ? p.toFixed(2) : p.toPrecision(4));

class OverlayPrimitive {
  constructor(o) {
    this.o = o;
    const renderer = { draw: (target) => target.useMediaCoordinateSpace(({ context }) => this.o.draw(context)) };
    this.views = [{ renderer: () => renderer, zOrder: () => 'top' }];
  }
  attached({ requestUpdate }) { this.o.requestUpdate = requestUpdate; }
  detached() { this.o.requestUpdate = () => {}; }
  updateAllViews() {}
  paneViews() { return this.views; }
}

export class TradeOverlay {
  constructor({ chart, series, container }) {
    this.chart = chart;
    this.series = series;
    this.container = container;
    this.bars = [];
    this.state = { plan: null, live: null, orders: [], last: null, handlers: {} };
    this.drag = null; // { key, part, override }
    this.selected = null; // 'live' | null
    this.buttons = []; // × buttons from the last draw: { x, y, r, act }
    this.priceLines = [];
    this.requestUpdate = () => {};
    this.primitive = new OverlayPrimitive(this);
    series.attachPrimitive(this.primitive);
    this.down = this.down.bind(this);
    this.move = this.move.bind(this);
    this.up = this.up.bind(this);
    container.addEventListener('pointerdown', this.down, true);
    container.addEventListener('pointermove', this.move, true);
    window.addEventListener('pointerup', this.up, true);
  }

  destroy() {
    this.container.removeEventListener('pointerdown', this.down, true);
    this.container.removeEventListener('pointermove', this.move, true);
    window.removeEventListener('pointerup', this.up, true);
    this.clearPriceLines();
    try { this.series.detachPrimitive(this.primitive); } catch { /* chart already gone */ }
  }

  setBars(bars) {
    this.bars = bars;
    this.requestUpdate();
  }

  setState(state) {
    this.state = { ...this.state, ...state };
    if (!this.drag) this.syncPriceLines();
    this.requestUpdate();
  }

  // Layout --------------------------------------------------------------------------------------

  y(price) { return price == null ? null : this.series.priceToCoordinate(price); }

  /** Every box and line to draw, with drag overrides applied. */
  items() {
    const { plan, live, orders, last } = this.state;
    const width = this.chart.timeScale().width();
    const lastX = this.bars.length ? this.chart.timeScale().logicalToCoordinate(this.bars.length - 1) ?? width - 80 : width - 80;
    const freeBox = () => {
      let x1 = Math.min(lastX + 14, width - 176);
      x1 = Math.max(x1, 8);
      return [x1, Math.min(x1 + 160, width - 6)];
    };
    const ov = (key) => (this.drag?.key === key ? this.drag.override : {});
    const out = [];

    if (plan && (plan.side === 'buy' || plan.side === 'short') && (plan.tp || plan.sl)) {
      const o = ov('plan');
      const entry = o.entry ?? num(plan.entry) ?? num(last);
      if (entry) {
        const [x1, x2] = freeBox();
        out.push({ key: 'plan', kind: 'plan', long: plan.side === 'buy', entry, tp: o.tp ?? num(plan.tp), sl: o.sl ?? num(plan.sl),
          qty: num(plan.qty), x1, x2, entryHandle: plan.entry != null, active: true });
      }
    }
    if (live) {
      const o = ov('live');
      const lx = logicalForTime(this.bars, live.openedAt);
      let x1 = lx == null ? 8 : this.chart.timeScale().logicalToCoordinate(lx) ?? 8;
      x1 = Math.max(8, Math.min(x1, lastX - 40));
      const x2 = Math.min(Math.max(lastX + 70, x1 + 150), width - 6);
      const tp = 'tp' in o ? o.tp : live.tp;
      const sl = 'sl' in o ? o.sl : live.sl;
      const sel = this.selected === 'live';
      const ghostPct = live.long ? 1 : -1;
      out.push({ key: 'live', kind: 'live', long: live.long, entry: live.avg, tp, sl, qty: live.qty, x1, x2, active: sel,
        ghost: sel ? { tp: tp == null ? live.avg * (1 + 0.05 * ghostPct) : null, sl: sl == null ? live.avg * (1 - 0.05 * ghostPct) : null } : null });
    }
    for (const ord of orders) {
      const key = `order:${ord.id}`;
      const o = ov(key);
      const entry = o.entry ?? ord.price;
      const tp = o.tp ?? ord.tp;
      const sl = o.sl ?? ord.sl;
      if (tp != null || sl != null) {
        const [x1, x2] = freeBox();
        out.push({ key, kind: 'orderBox', ord, long: ord.side === 'buy', entry, tp, sl, qty: ord.qty, x1, x2, entryHandle: true, active: true });
      } else {
        out.push({ key, kind: 'orderLine', ord, entry, width });
      }
    }
    return out;
  }

  geom(it) {
    return {
      x1: it.x1, x2: it.x2, yEntry: this.y(it.entry), yTarget: this.y(it.tp), yStop: this.y(it.sl),
      active: it.active, entryHandle: it.entryHandle,
      ghost: it.ghost ? { yTarget: this.y(it.ghost.tp), yStop: this.y(it.ghost.sl) } : null,
    };
  }

  // Drawing ---------------------------------------------------------------------------------------

  draw(ctx) {
    this.buttons = [];
    const last = num(this.state.last);
    for (const it of this.items()) {
      if (it.kind === 'orderLine') {
        this.drawOrderLine(ctx, it);
        continue;
      }
      const g = this.geom(it);
      if (g.yEntry == null) continue;
      const labels = boxLabels({ long: it.long, entry: it.entry, target: it.tp, stop: it.sl, qty: it.qty,
        last: it.kind === 'live' ? last : null });
      drawPositionBox(ctx, g, labels);
      if (it.kind === 'live' && it.active) {
        for (const [role, y, ghostY, color, text] of [
          ['take_profit', g.yTarget, g.ghost?.yTarget, GAIN, 'Drag to set auto-sell'],
          ['stop_loss', g.yStop, g.ghost?.yStop, LOSS, 'Drag to set loss limit'],
        ]) {
          if (y != null) this.closeButton(ctx, it.x2 + 12, y, color, { remove: role });
          else if (ghostY != null) pill(ctx, text, it.x2 + 6, ghostY, 'rgba(22,26,38,0.92)', color, 'left');
        }
      }
      if (it.kind === 'orderBox') {
        this.orderTag(ctx, it, g.yEntry);
      }
    }
  }

  closeButton(ctx, x, y, color, act) {
    ctx.save();
    ctx.fillStyle = 'rgba(22,26,38,0.95)';
    ctx.strokeStyle = color;
    ctx.lineWidth = 1.25;
    ctx.beginPath();
    ctx.arc(x, y, 7.5, 0, Math.PI * 2);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(x - 2.75, y - 2.75); ctx.lineTo(x + 2.75, y + 2.75);
    ctx.moveTo(x + 2.75, y - 2.75); ctx.lineTo(x - 2.75, y + 2.75);
    ctx.stroke();
    ctx.restore();
    this.buttons.push({ x, y, r: 9, act });
  }

  orderTag(ctx, it, y) {
    const o = it.ord;
    const color = o.side === 'buy' || o.side === 'cover' ? GAIN : LOSS;
    const box = pill(ctx, `${SIDE[o.side]} ${o.qtyText} ${o.type === 'stop' ? 'stop' : '@'} ${fmt(it.entry)}`,
      Math.max(it.x1 - 22, 70), y, 'rgba(22,26,38,0.95)', color, 'right');
    this.closeButton(ctx, box.x + box.w + 11, y, color, { cancel: o.raw });
  }

  drawOrderLine(ctx, it) {
    const y = this.y(it.entry);
    if (y == null) return;
    const o = it.ord;
    const color = o.side === 'buy' || o.side === 'cover' ? GAIN : LOSS;
    ctx.save();
    ctx.strokeStyle = color;
    ctx.globalAlpha = this.drag?.key === it.key ? 1 : 0.75;
    ctx.setLineDash([6, 4]);
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0, Math.round(y) + 0.5);
    ctx.lineTo(it.width, Math.round(y) + 0.5);
    ctx.stroke();
    ctx.restore();
    const box = pill(ctx, `${SIDE[o.side]} ${o.qtyText} ${o.type === 'stop' ? 'stop' : '@'} ${fmt(it.entry)}`,
      it.width - 34, y, 'rgba(22,26,38,0.95)', color, 'right');
    this.closeButton(ctx, box.x + box.w + 13, y, color, { cancel: o.raw });
  }

  // Price-axis labels for the lines ----------------------------------------------------------------

  clearPriceLines() {
    for (const l of this.priceLines) {
      try { this.series.removePriceLine(l); } catch { /* already gone */ }
    }
    this.priceLines = [];
  }

  syncPriceLines() {
    this.clearPriceLines();
    const add = (price, color) => {
      if (price == null || !Number.isFinite(price)) return;
      this.priceLines.push(this.series.createPriceLine({ price, color, lineVisible: false, axisLabelVisible: true, title: '' }));
    };
    for (const it of this.items()) {
      if (it.kind === 'orderLine') add(it.entry, it.ord.side === 'buy' || it.ord.side === 'cover' ? GAIN : LOSS);
      else {
        add(it.tp, GAIN);
        add(it.sl, LOSS);
        if (it.kind !== 'live') add(it.entry, ACCENT);
      }
    }
  }

  // Interaction ------------------------------------------------------------------------------------

  local(e) {
    const r = this.container.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  }

  hit(x, y) {
    for (const b of this.buttons) {
      if (Math.hypot(x - b.x, y - b.y) <= b.r) return { button: b.act };
    }
    const items = this.items();
    for (let i = items.length - 1; i >= 0; i--) {
      const it = items[i];
      if (it.kind === 'orderLine') {
        const ly = this.y(it.entry);
        if (ly != null && Math.abs(y - ly) <= TOL) return { it, part: 'entry' };
        continue;
      }
      const part = hitPositionBox(this.geom(it), x, y, TOL);
      if (!part) continue;
      if (it.kind === 'live' && (part === 'entry' || part === 'body')) return { it, part: 'select' };
      if (part === 'body' || part === 'right') return { it, part: 'select' };
      if (part === 'entry' && !it.entryHandle && it.kind !== 'orderLine') return { it, part: 'select' };
      return { it, part };
    }
    return null;
  }

  stop(e) {
    e.stopImmediatePropagation();
    e.preventDefault();
  }

  down(e) {
    if (e.button !== 0) return;
    const { x, y } = this.local(e);
    if (x > this.chart.timeScale().width() + 30) return;
    const h = this.hit(x, y);
    const { handlers } = this.state;
    if (!h) {
      if (this.selected) { this.selected = null; this.requestUpdate(); }
      return;
    }
    this.stop(e);
    if (h.button) {
      if (h.button.cancel) handlers.onOrderCancel?.(h.button.cancel);
      if (h.button.remove) handlers.onExitRemove?.(h.button.remove);
      return;
    }
    if (h.it.kind === 'live') this.selected = 'live';
    if (h.part === 'select') { this.requestUpdate(); return; }
    if (h.it.kind === 'live' && !handlers.onExitsDrop) { this.requestUpdate(); return; }
    if (h.it.kind.startsWith('order') && !handlers.onOrderDrop) return;
    this.drag = { key: h.it.key, part: h.part, it: h.it, override: {} };
    this.chart.applyOptions({ handleScroll: false, handleScale: false });
    this.container.style.cursor = 'ns-resize';
    this.requestUpdate();
  }

  move(e) {
    const { x, y } = this.local(e);
    if (!this.drag) {
      const h = this.hit(x, y);
      const cur = !h ? '' : h.button ? 'pointer' : h.part === 'select' ? 'pointer' : 'ns-resize';
      if (this.container.style.cursor !== cur && !this.container.style.cursor.startsWith('cross')) this.container.style.cursor = cur;
      return;
    }
    this.stop(e);
    const price = this.series.coordinateToPrice(y);
    if (price == null || price <= 0) return;
    const field = { target: 'tp', stop: 'sl', entry: 'entry' }[this.drag.part];
    this.drag.override = { ...this.drag.override, [field]: price };
    if (this.drag.key === 'plan') {
      this.state.handlers.onPlanDrag?.({ [field]: priceText(price) });
    }
    this.syncPriceLines();
    this.requestUpdate();
  }

  up() {
    const d = this.drag;
    if (!d) return;
    this.drag = null;
    this.chart.applyOptions({ handleScroll: true, handleScale: true });
    this.container.style.cursor = '';
    const { handlers } = this.state;
    const o = d.override;
    if (d.key === 'live' && Object.keys(o).length) {
      const live = this.state.live;
      // Optimistic: show the new price until the server answers (the desk reloads either way).
      this.state.live = { ...live, ...o };
      handlers.onExitsDrop?.({ tp: priceText('tp' in o ? o.tp : live.tp), sl: priceText('sl' in o ? o.sl : live.sl) });
    } else if (d.key.startsWith('order:') && Object.keys(o).length) {
      const ord = d.it.ord;
      handlers.onOrderDrop?.(ord.raw, {
        price: priceText(o.entry ?? ord.price), tp: priceText(o.tp ?? ord.tp), sl: priceText(o.sl ?? ord.sl),
      });
    }
    this.syncPriceLines();
    this.requestUpdate();
  }
}
