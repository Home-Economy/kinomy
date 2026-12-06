import { distToSegment, fmt, label, strokeLine } from './geometry.js';

const LEVELS = [0, 0.618, 1, 1.618, 2.618];

/** Trend-based extension: the move from the first to the second point, projected from the third. */
export const FibExtension = {
  type: 'fibext',
  label: 'Fib extension',
  points: 3,
  levels([p1, p2, p3 = p2]) {
    return LEVELS.map((l) => ({ level: l, price: p3 + (p2 - p1) * l }));
  },
  draw(ctx, pts, { color, prices, priceToY }) {
    ctx.save();
    ctx.setLineDash([4, 4]);
    for (let i = 1; i < pts.length; i++) strokeLine(ctx, pts[i - 1], pts[i]);
    ctx.restore();
    if (pts.length < 3) return;
    const x0 = pts[2].x;
    const x1 = Math.max(...pts.map((p) => p.x)) + Math.abs(pts[1].x - pts[0].x);
    for (const { level, price } of this.levels(prices)) {
      const y = priceToY(price);
      if (y == null) continue;
      strokeLine(ctx, { x: x0, y }, { x: x1, y });
      label(ctx, `${level}  ${fmt(price)}`, x0 + 4, y, color);
    }
  },
  hit(pts, x, y, tol, { prices, priceToY }) {
    for (let i = 1; i < pts.length; i++) {
      if (distToSegment(x, y, pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y) <= tol) return true;
    }
    if (pts.length < 3) return false;
    const x1 = Math.max(...pts.map((p) => p.x)) + Math.abs(pts[1].x - pts[0].x);
    if (x < pts[2].x - tol || x > x1 + tol) return false;
    return this.levels(prices).some(({ price }) => {
      const ly = priceToY(price);
      return ly != null && Math.abs(y - ly) <= tol;
    });
  },
};
