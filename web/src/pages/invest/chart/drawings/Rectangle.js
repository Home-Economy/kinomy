import { distToSegment } from './geometry.js';

/** A box between two corners, lightly filled. */
export const Rectangle = {
  type: 'rect',
  label: 'Rectangle',
  points: 2,
  draw(ctx, [a, b], { color, style }) {
    const x = Math.min(a.x, b.x);
    const y = Math.min(a.y, b.y);
    const w = Math.abs(b.x - a.x);
    const h = Math.abs(b.y - a.y);
    ctx.save();
    ctx.globalAlpha = style?.fill ?? 0.12;
    ctx.fillStyle = color;
    ctx.fillRect(x, y, w, h);
    ctx.restore();
    ctx.strokeRect(x, y, w, h);
  },
  hit([a, b], x, y, tol) {
    const c = [a, { x: b.x, y: a.y }, b, { x: a.x, y: b.y }];
    for (let i = 0; i < 4; i++) {
      const p = c[i];
      const q = c[(i + 1) % 4];
      if (distToSegment(x, y, p.x, p.y, q.x, q.y) <= tol) return true;
    }
    return x >= Math.min(a.x, b.x) && x <= Math.max(a.x, b.x) && y >= Math.min(a.y, b.y) && y <= Math.max(a.y, b.y);
  },
};
