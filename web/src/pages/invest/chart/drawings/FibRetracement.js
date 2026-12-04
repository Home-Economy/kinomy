import { fmt, label, strokeLine } from './geometry.js';

const LEVELS = [0, 0.236, 0.382, 0.5, 0.618, 0.786, 1];

/** Retracement levels of the move from the first point to the second. */
export const FibRetracement = {
  type: 'fib',
  label: 'Fib retracement',
  points: 2,
  levels(prices) {
    const [p1, p2] = prices;
    return LEVELS.map((l) => ({ level: l, price: p2 - (p2 - p1) * l }));
  },
  draw(ctx, [a, b], { color, prices, priceToY }) {
    const x0 = Math.min(a.x, b.x);
    const x1 = Math.max(a.x, b.x);
    ctx.save();
    ctx.setLineDash([4, 4]);
    strokeLine(ctx, a, b);
    ctx.restore();
    for (const { level, price } of this.levels(prices)) {
      const y = priceToY(price);
      if (y == null) continue;
      strokeLine(ctx, { x: x0, y }, { x: x1, y });
      label(ctx, `${(level * 100).toFixed(1)}%  ${fmt(price)}`, x0 + 4, y, color);
    }
  },
  hit([a, b], x, y, tol, { prices, priceToY }) {
    if (x < Math.min(a.x, b.x) - tol || x > Math.max(a.x, b.x) + tol) return false;
    return this.levels(prices).some(({ price }) => {
      const ly = priceToY(price);
      return ly != null && Math.abs(y - ly) <= tol;
    });
  },
};
