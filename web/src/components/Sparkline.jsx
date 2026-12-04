/** A tiny line chart of numbers (display only), green when it ends up, red when down. */
export default function Sparkline({ values, width = 96, height = 32, className = '' }) {
  const pts = (values ?? []).filter((v) => Number.isFinite(v));
  if (pts.length < 2) return <svg width={width} height={height} className={className} aria-hidden="true" />;
  const min = Math.min(...pts);
  const max = Math.max(...pts);
  const span = max - min || 1;
  const step = width / (pts.length - 1);
  const d = pts.map((v, i) => `${i ? 'L' : 'M'}${(i * step).toFixed(1)},${(height - 2 - ((v - min) / span) * (height - 4)).toFixed(1)}`).join('');
  const up = pts.at(-1) >= pts[0];
  return (
    <svg width={width} height={height} viewBox={`0 0 ${width} ${height}`} className={className} aria-hidden="true">
      <path d={d} fill="none" strokeWidth="1.75" strokeLinejoin="round" strokeLinecap="round"
        className={up ? 'stroke-gain' : 'stroke-loss'} />
    </svg>
  );
}
