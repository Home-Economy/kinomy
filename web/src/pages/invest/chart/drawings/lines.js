// Line tools: extended line, horizontal ray, vertical line, parallel channel.
import { distToSegment, fmt, label, rayEnd, strokeLine } from './geometry.js';

/** Through two points, to both edges of the chart. */
export const ExtendedLine = {
  type: 'xline',
  label: 'Extended line',
  points: 2,
  ends([a, b], width) {
    return [rayEnd(b, a, width), rayEnd(a, b, width)];
  },
  draw(ctx, pts, { width }) {
    const [p, q] = this.ends(pts, width);
    strokeLine(ctx, p, q);
  },
  hit(pts, x, y, tol, { width }) {
    const [p, q] = this.ends(pts, width);
    return distToSegment(x, y, p.x, p.y, q.x, q.y) <= tol;
  },
};

/** A price level from a point to the right edge. */
export const HorizontalRay = {
  type: 'hray',
  label: 'Horizontal ray',
  points: 1,
  draw(ctx, [a], { width, color, prices }) {
    strokeLine(ctx, a, { x: width, y: a.y });
    label(ctx, fmt(prices[0]), a.x + 4, a.y, color);
  },
  hit([a], x, y, tol) {
    return x >= a.x - tol && Math.abs(y - a.y) <= tol;
  },
};

/** A moment in time, top to bottom. */
export const VerticalLine = {
  type: 'vline',
  label: 'Vertical line',
  points: 1,
  draw(ctx, [a], { height }) {
    strokeLine(ctx, { x: a.x, y: 0 }, { x: a.x, y: height });
  },
  hit([a], x, _y, tol) {
    return Math.abs(x - a.x) <= tol;
  },
};

/** Two parallel lines: the first two points, and the same line through the third. */
export const ParallelChannel = {
  type: 'channel',
  label: 'Parallel channel',
  points: 3,
  lines([a, b, c]) {
    const slope = b.x === a.x ? 0 : (b.y - a.y) / (b.x - a.x);
    const dy = c ? c.y - (a.y + slope * (c.x - a.x)) : 0;
    return [[a, b], [{ x: a.x, y: a.y + dy }, { x: b.x, y: b.y + dy }]];
  },
  draw(ctx, pts, { style }) {
    const [[a, b], [c, d]] = this.lines(pts);
    ctx.save();
    ctx.globalAlpha = style.fill;
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.lineTo(d.x, d.y);
    ctx.lineTo(c.x, c.y);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
    strokeLine(ctx, a, b);
    strokeLine(ctx, c, d);
    ctx.save();
    ctx.setLineDash([4, 4]);
    ctx.globalAlpha = 0.6;
    strokeLine(ctx, { x: a.x, y: (a.y + c.y) / 2 }, { x: b.x, y: (b.y + d.y) / 2 });
    ctx.restore();
  },
  hit(pts, x, y, tol) {
    return this.lines(pts).some(([p, q]) => distToSegment(x, y, p.x, p.y, q.x, q.y) <= tol);
  },
};
