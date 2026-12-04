import { distToSegment, rayEnd, strokeLine } from './geometry.js';

/** From the first point through the second, to the edge of the chart. */
export const Ray = {
  type: 'ray',
  label: 'Ray',
  points: 2,
  draw(ctx, [a, b], { width }) {
    strokeLine(ctx, a, rayEnd(a, b, width));
  },
  hit([a, b], x, y, tol, { width }) {
    const e = rayEnd(a, b, width);
    return distToSegment(x, y, a.x, a.y, e.x, e.y) <= tol;
  },
};
