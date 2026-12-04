import { distToSegment, strokeLine } from './geometry.js';

/** A segment between two points. */
export const TrendLine = {
  type: 'trend',
  label: 'Trend line',
  points: 2,
  draw(ctx, [a, b]) {
    strokeLine(ctx, a, b);
  },
  hit([a, b], x, y, tol) {
    return distToSegment(x, y, a.x, a.y, b.x, b.y) <= tol;
  },
};
