// Measuring tools: how far the price moved, and how long it took.
import { fmt, strokeLine } from './geometry.js';
import { pill } from '../trading/positionBox.js';

const inBox = ([a, b], x, y, tol) => x >= Math.min(a.x, b.x) - tol && x <= Math.max(a.x, b.x) + tol
  && y >= Math.min(a.y, b.y) - tol && y <= Math.max(a.y, b.y) + tol;

function zone(ctx, a, b, up, style) {
  ctx.save();
  ctx.globalAlpha = style.fill + 0.04;
  ctx.fillStyle = up ? '#34d399' : '#f87171';
  ctx.fillRect(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.abs(b.x - a.x), Math.abs(b.y - a.y));
  ctx.restore();
}

function arrowHead(ctx, tip, dx, dy) {
  ctx.beginPath();
  ctx.moveTo(tip.x, tip.y);
  ctx.lineTo(tip.x - dx * 6 - dy * 4, tip.y - dy * 6 - dx * 4);
  ctx.lineTo(tip.x - dx * 6 + dy * 4, tip.y - dy * 6 + dx * 4);
  ctx.closePath();
  ctx.fill();
}

function duration(seconds) {
  const s = Math.abs(seconds);
  if (s >= 86400 * 2) return `${Math.round(s / 86400)} days`;
  if (s >= 3600) return `${Math.round(s / 3600)} hours`;
  return `${Math.max(1, Math.round(s / 60))} min`;
}

/** The change in price between two points, in dollars and percent. */
export const PriceRange = {
  type: 'prange',
  label: 'Price range',
  points: 2,
  draw(ctx, [a, b], { prices, style }) {
    const up = prices[1] >= prices[0];
    zone(ctx, a, b, up, style);
    const x = (a.x + b.x) / 2;
    ctx.save();
    ctx.setLineDash([]);
    strokeLine(ctx, { x, y: a.y }, { x, y: b.y });
    arrowHead(ctx, { x, y: b.y }, 0, up ? -1 : 1);
    ctx.restore();
    const d = prices[1] - prices[0];
    const pct = prices[0] ? (d / prices[0]) * 100 : 0;
    pill(ctx, `${d >= 0 ? '+' : '−'}${fmt(Math.abs(d))} (${pct >= 0 ? '+' : '−'}${Math.abs(pct).toFixed(2)}%)`,
      x, b.y + (up ? -16 : 16), up ? '#34d399' : '#f87171');
  },
  hit: (pts, x, y, tol) => inBox(pts, x, y, tol),
};

/** The time between two points, in bars and as a duration. */
export const DateRange = {
  type: 'drange',
  label: 'Date range',
  points: 2,
  draw(ctx, [a, b], { raw, barsBetween, style }) {
    zone(ctx, a, b, true, { ...style, fill: style.fill - 0.06 });
    const y = (a.y + b.y) / 2;
    ctx.save();
    ctx.setLineDash([]);
    strokeLine(ctx, { x: a.x, y }, { x: b.x, y });
    arrowHead(ctx, { x: b.x, y }, b.x >= a.x ? 1 : -1, 0);
    ctx.restore();
    const n = barsBetween(raw[0].time, raw[1].time);
    const text = `${n == null ? '' : `${Math.round(Math.abs(n))} bars, `}${duration(raw[1].time - raw[0].time)}`;
    pill(ctx, text, (a.x + b.x) / 2, Math.max(a.y, b.y) + 16, '#7b9bff');
  },
  hit: (pts, x, y, tol) => inBox(pts, x, y, tol),
};
