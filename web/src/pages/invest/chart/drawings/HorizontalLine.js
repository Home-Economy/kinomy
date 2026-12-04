import { fmt, label, strokeLine } from './geometry.js';

/** A price level across the whole chart. */
export const HorizontalLine = {
  type: 'hline',
  label: 'Horizontal line',
  points: 1,
  draw(ctx, [a], { width, color, prices }) {
    strokeLine(ctx, { x: 0, y: a.y }, { x: width, y: a.y });
    label(ctx, fmt(prices[0]), 6, a.y, color);
  },
  hit([a], _x, y, tol) {
    return Math.abs(y - a.y) <= tol;
  },
};
