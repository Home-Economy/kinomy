// Small geometry helpers for drawing tools (CSS pixel coordinates).
export function distToSegment(px, py, ax, ay, bx, by) {
  const dx = bx - ax;
  const dy = by - ay;
  const len2 = dx * dx + dy * dy;
  const t = len2 ? Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0;
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}

/** Where the ray from a through b leaves the box [0, width] x [-big, big]. */
export function rayEnd(a, b, width) {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  if (dx === 0) return { x: b.x, y: dy >= 0 ? 1e5 : -1e5 };
  const x = dx > 0 ? width : 0;
  return { x, y: a.y + (dy / dx) * (x - a.x) };
}

export function strokeLine(ctx, a, b) {
  ctx.beginPath();
  ctx.moveTo(a.x, a.y);
  ctx.lineTo(b.x, b.y);
  ctx.stroke();
}

export function label(ctx, text, x, y, color) {
  ctx.font = '600 11px Inter, system-ui, sans-serif';
  ctx.fillStyle = color;
  ctx.textBaseline = 'bottom';
  ctx.fillText(text, x, y - 3);
}

export const fmt = (p) => (Math.abs(p) >= 1 ? p.toFixed(2) : p.toPrecision(4));
