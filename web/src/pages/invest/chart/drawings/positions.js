// Long Position and Short Position: a plan drawn on the chart, with no order
// behind it. One click places the entry with a target and stop either side
// and a width of 20 bars; drag the handles to adjust. Points: entry, target
// (its time sets the right edge), stop.
import { boxLabels, drawPositionBox, hitPositionBox } from '../trading/positionBox.js';

function make(type, label, long) {
  return {
    type,
    label,
    points: 1,
    create(p, { shiftBars }) {
      const dir = long ? 1 : -1;
      return [p, { time: shiftBars(p.time, 20), price: p.price * (1 + 0.03 * dir) }, { time: p.time, price: p.price * (1 - 0.015 * dir) }];
    },
    geom(pts) {
      const [e, t, s] = pts;
      return { x1: Math.min(e.x, t.x), x2: Math.max(e.x, t.x, e.x + 24), yEntry: e.y, yTarget: t.y, yStop: s?.y };
    },
    draw(ctx, pts, { raw }) {
      if (pts.length < 3) return;
      ctx.setLineDash([]);
      const [e, t, s] = raw.map((q) => q.price);
      drawPositionBox(ctx, this.geom(pts), boxLabels({ long, entry: e, target: t, stop: s, qty: null }));
    },
    hit(pts, x, y, tol) {
      return pts.length >= 3 && Boolean(hitPositionBox(this.geom(pts), x, y, tol));
    },
  };
}

export const LongPosition = make('long', 'Long position', true);
export const ShortPosition = make('short', 'Short position', false);
