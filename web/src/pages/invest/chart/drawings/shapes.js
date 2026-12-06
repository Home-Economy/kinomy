// Shape tools: ellipse, path (click to add points), brush (freehand).
import { distToSegment } from './geometry.js';

const nearPolyline = (pts, x, y, tol) => pts.some((p, i) => i > 0 && distToSegment(x, y, pts[i - 1].x, pts[i - 1].y, p.x, p.y) <= tol);

/** An ellipse inside the box between two corners. */
export const Ellipse = {
  type: 'ellipse',
  label: 'Ellipse',
  points: 2,
  draw(ctx, [a, b], { style }) {
    const cx = (a.x + b.x) / 2;
    const cy = (a.y + b.y) / 2;
    ctx.beginPath();
    ctx.ellipse(cx, cy, Math.abs(b.x - a.x) / 2, Math.abs(b.y - a.y) / 2, 0, 0, Math.PI * 2);
    ctx.save();
    ctx.globalAlpha = style.fill;
    ctx.fill();
    ctx.restore();
    ctx.stroke();
  },
  hit([a, b], x, y, tol) {
    const rx = Math.abs(b.x - a.x) / 2 + tol;
    const ry = Math.abs(b.y - a.y) / 2 + tol;
    const dx = (x - (a.x + b.x) / 2) / rx;
    const dy = (y - (a.y + b.y) / 2) / ry;
    return dx * dx + dy * dy <= 1;
  },
};

/** Connected segments: click each point, double-click or Enter to finish. */
export const Path = {
  type: 'path',
  label: 'Path',
  points: 'multi',
  draw(ctx, pts) {
    ctx.beginPath();
    pts.forEach((p, i) => (i ? ctx.lineTo(p.x, p.y) : ctx.moveTo(p.x, p.y)));
    ctx.stroke();
  },
  hit: (pts, x, y, tol) => nearPolyline(pts, x, y, tol),
};

/** Freehand: press and drag. */
export const Brush = {
  type: 'brush',
  label: 'Brush',
  points: 'free',
  defaults: { width: 2 },
  draw(ctx, pts) {
    if (pts.length < 2) return;
    ctx.beginPath();
    ctx.moveTo(pts[0].x, pts[0].y);
    for (let i = 1; i < pts.length - 1; i++) {
      const mx = (pts[i].x + pts[i + 1].x) / 2;
      const my = (pts[i].y + pts[i + 1].y) / 2;
      ctx.quadraticCurveTo(pts[i].x, pts[i].y, mx, my);
    }
    ctx.lineTo(pts.at(-1).x, pts.at(-1).y);
    ctx.stroke();
  },
  hit: (pts, x, y, tol) => nearPolyline(pts, x, y, tol + 2),
};
