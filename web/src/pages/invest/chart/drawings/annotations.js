// Annotation tools: text, callout, arrow.
import { distToSegment, strokeLine } from './geometry.js';

const FONT = '600 13px Inter, system-ui, sans-serif';
const textOf = (style) => style.text || 'Text';
const textWidth = (t) => t.length * 7.4; // close enough for hit-testing

/** A note at a point. Edit the words in the style bar. */
export const Text = {
  type: 'text',
  label: 'Text',
  points: 1,
  draw(ctx, [a], { style }) {
    ctx.save();
    ctx.setLineDash([]);
    ctx.font = FONT;
    ctx.textBaseline = 'middle';
    ctx.fillText(textOf(style), a.x + 6, a.y);
    ctx.restore();
  },
  hit([a], x, y, tol, { style }) {
    return x >= a.x - tol && x <= a.x + 6 + textWidth(textOf(style)) + tol && Math.abs(y - a.y) <= 9 + tol;
  },
};

function bubble(b, style) {
  const w = textWidth(textOf(style)) + 20;
  return { x: b.x - w / 2, y: b.y - 15, w, h: 30 };
}

/** A label in a bubble, pointing at the first point. */
export const Callout = {
  type: 'callout',
  label: 'Callout',
  points: 2,
  draw(ctx, [a, b], { style, color }) {
    const r = bubble(b, style);
    ctx.save();
    ctx.setLineDash([]);
    strokeLine(ctx, a, b);
    ctx.fillStyle = '#161a26';
    ctx.beginPath();
    ctx.roundRect(r.x, r.y, r.w, r.h, 8);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = color;
    ctx.font = FONT;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(textOf(style), b.x, b.y);
    ctx.restore();
  },
  hit([a, b], x, y, tol, { style }) {
    const r = bubble(b, style);
    if (x >= r.x - tol && x <= r.x + r.w + tol && y >= r.y - tol && y <= r.y + r.h + tol) return true;
    return distToSegment(x, y, a.x, a.y, b.x, b.y) <= tol;
  },
};

/** A line with an arrowhead at the second point. */
export const Arrow = {
  type: 'arrow',
  label: 'Arrow',
  points: 2,
  defaults: { width: 2 },
  draw(ctx, [a, b], { style }) {
    strokeLine(ctx, a, b);
    const ang = Math.atan2(b.y - a.y, b.x - a.x);
    const len = 9 + style.width * 2;
    ctx.save();
    ctx.setLineDash([]);
    ctx.beginPath();
    ctx.moveTo(b.x, b.y);
    ctx.lineTo(b.x - len * Math.cos(ang - 0.45), b.y - len * Math.sin(ang - 0.45));
    ctx.lineTo(b.x - len * Math.cos(ang + 0.45), b.y - len * Math.sin(ang + 0.45));
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  },
  hit([a, b], x, y, tol) {
    return distToSegment(x, y, a.x, a.y, b.x, b.y) <= tol;
  },
};
