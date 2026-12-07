// Draws a TradingView-style position box: a green zone from the entry to the
// target, a red zone from the entry to the stop, the entry line between, and
// label pills (target and stop outside the box, quantity / P&L / risk-reward
// in the middle). Used by the live trade overlay and the saved Long/Short
// Position drawings. CSS pixel coordinates.

export const GAIN = '#34d399';
export const LOSS = '#f87171';
const INK = '#0b0d14';
const FONT = '600 11.5px Inter, system-ui, sans-serif';

/** A rounded label. align: where x sits ('center' | 'left' | 'right'). Clamped inside boundsWidth if given. */
export function pill(ctx, lines, x, y, bg, fg = INK, align = 'center', boundsWidth = null) {
  const text = Array.isArray(lines) ? lines : [lines];
  ctx.save();
  ctx.font = FONT;
  const w = Math.max(...text.map((t) => ctx.measureText(t).width)) + 14;
  const lh = 15;
  const h = text.length * lh + 6;
  let left = align === 'center' ? x - w / 2 : align === 'right' ? x - w : x;
  if (boundsWidth != null && boundsWidth > 0) {
    left = Math.max(4, Math.min(left, boundsWidth - w - 4));
  }
  const top = y - h / 2;
  ctx.fillStyle = bg;
  ctx.beginPath();
  ctx.roundRect(left, top, w, h, 5);
  ctx.fill();
  ctx.fillStyle = fg;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  text.forEach((t, i) => ctx.fillText(t, left + w / 2, top + 3 + lh / 2 + i * lh));
  ctx.restore();
  return { x: left, y: top, w, h };
}

function handle(ctx, x, y, color, square) {
  ctx.save();
  ctx.fillStyle = '#161a26';
  ctx.strokeStyle = color;
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  if (square) ctx.roundRect(x - 4.5, y - 4.5, 9, 9, 2);
  else ctx.arc(x, y, 4.5, 0, Math.PI * 2);
  ctx.fill();
  ctx.stroke();
  ctx.restore();
}

function hline(ctx, x1, x2, y, color, dash = []) {
  ctx.save();
  ctx.strokeStyle = color;
  ctx.lineWidth = 1;
  ctx.setLineDash(dash);
  ctx.beginPath();
  ctx.moveTo(Math.round(x1), Math.round(y) + 0.5);
  ctx.lineTo(Math.round(x2), Math.round(y) + 0.5);
  ctx.stroke();
  ctx.restore();
}

/**
 * g: { x1, x2, yEntry, yTarget?, yStop?, active (show handles), ghost?: { yTarget?, yStop? } }
 * labels: { target?, stop?, center? } (string or string[] each)
 */
export function drawPositionBox(ctx, g, labels = {}) {
  const { x1, x2, yEntry, yTarget, yStop } = g;
  const w = x2 - x1;
  ctx.save();
  if (yTarget != null) {
    ctx.fillStyle = 'rgba(52, 211, 153, 0.16)';
    ctx.fillRect(x1, Math.min(yEntry, yTarget), w, Math.abs(yTarget - yEntry));
    hline(ctx, x1, x2, yTarget, 'rgba(52, 211, 153, 0.7)');
  }
  if (yStop != null) {
    ctx.fillStyle = 'rgba(248, 113, 113, 0.16)';
    ctx.fillRect(x1, Math.min(yEntry, yStop), w, Math.abs(yStop - yEntry));
    hline(ctx, x1, x2, yStop, 'rgba(248, 113, 113, 0.7)');
  }
  for (const [y, color] of [[g.ghost?.yTarget, GAIN], [g.ghost?.yStop, LOSS]]) {
    if (y != null) hline(ctx, x1, x2, y, color, [4, 4]);
  }
  hline(ctx, x1, x2, yEntry, '#98a0b3');

  const cx = x1 + w / 2;
  const bw = g.boundsWidth ?? null;
  if (yTarget != null && labels.target) {
    const above = yTarget < yEntry;
    pill(ctx, labels.target, cx, yTarget + (above ? -16 : 16), GAIN, INK, 'center', bw);
  }
  if (yStop != null && labels.stop) {
    const above = yStop < yEntry;
    pill(ctx, labels.stop, cx, yStop + (above ? -16 : 16), LOSS, INK, 'center', bw);
  }
  if (labels.center) {
    // Sit the centre label in the stop zone, as TradingView does, unless there is none.
    const ref = yStop ?? yTarget;
    const y = ref == null ? yEntry + 18 : yEntry + Math.sign(ref - yEntry || 1) * 22;
    pill(ctx, labels.center, cx, y, (labels.centerTone ?? 0) >= 0 ? GAIN : LOSS, INK, 'center', bw);
  }
  if (g.active) {
    if (yTarget != null) handle(ctx, x1, yTarget, '#7b9bff', true);
    if (yStop != null) handle(ctx, x1, yStop, '#7b9bff', true);
    if (g.entryHandle) handle(ctx, x1, yEntry, '#7b9bff', false);
    if (g.widthHandle) handle(ctx, x2, yEntry, '#7b9bff', true);
  }
  ctx.restore();
}

/** Which part of a box is under (x, y): 'target' | 'stop' | 'entry' | 'right' | 'body' | null. */
export function hitPositionBox(g, x, y, tol = 6) {
  const inX = x >= g.x1 - tol && x <= g.x2 + tol;
  if (!inX) return null;
  if (g.widthHandle && Math.hypot(x - g.x2, y - g.yEntry) <= tol + 2) return 'right';
  if (g.yTarget != null && Math.abs(y - g.yTarget) <= tol) return 'target';
  if (g.yStop != null && Math.abs(y - g.yStop) <= tol) return 'stop';
  if (g.ghost?.yTarget != null && Math.abs(y - g.ghost.yTarget) <= tol) return 'target';
  if (g.ghost?.yStop != null && Math.abs(y - g.ghost.yStop) <= tol) return 'stop';
  if (Math.abs(y - g.yEntry) <= tol) return 'entry';
  const ys = [g.yEntry, g.yTarget, g.yStop].filter((v) => v != null);
  if (y >= Math.min(...ys) && y <= Math.max(...ys)) return 'body';
  return null;
}

const money = (n) => `${n < 0 ? '−' : '+'}$${Math.abs(n).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const price = (p) => {
  const abs = Math.abs(p);
  if (abs >= 1) return p.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  if (abs === 0) return '0.00';
  const dec = Math.min(8, Math.max(2, -Math.floor(Math.log10(abs)) + 3));
  return p.toFixed(dec).replace(/(\.\d{2,}?)0+$/, '$1');
};
const qtyStr = (q) => q.toFixed(8).replace(/\.?0+$/, '') || '0';
const pct = (n) => `${n >= 0 ? '+' : '−'}${Math.abs(n).toFixed(2)}%`;

/** Label text for a box. long: true for a buy. qty may be null (unknown size). */
export function boxLabels({ long, entry, target, stop, qty, last }) {
  const dir = long ? 1 : -1;
  const out = {};
  if (target != null) {
    const parts = [`Target ${price(target)} (${pct((target / entry - 1) * 100)})`];
    if (qty) parts[0] += `  ${money((target - entry) * qty * dir)}`;
    out.target = parts;
  }
  if (stop != null) {
    const parts = [`Stop ${price(stop)} (${pct((stop / entry - 1) * 100)})`];
    if (qty) parts[0] += `  ${money((stop - entry) * qty * dir)}`;
    out.stop = parts;
  }
  const center = [];
  const pnl = last != null && qty ? (last - entry) * qty * dir : null;
  if (pnl != null) center.push(`Open P&L ${money(pnl)}${qty ? `, Qty ${qtyStr(qty)}` : ''}`);
  else if (qty) center.push(`Qty ${qtyStr(qty)}`);
  if (target != null && stop != null && Math.abs(stop - entry) > 0) {
    center.push(`Risk/reward ${(Math.abs(target - entry) / Math.abs(stop - entry)).toFixed(2)}`);
  }
  if (center.length) out.center = center;
  out.centerTone = pnl ?? 0;
  return out;
}
