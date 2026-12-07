import { AnimatedMoney } from '../../components/Motion.jsx';

const SPARKS = Array.from({ length: 14 }, (_, i) => {
  const angle = (i / 14) * Math.PI * 2;
  const dist = 56 + (i % 3) * 20;
  const colors = ['bg-gain', 'bg-accent-text', 'bg-caramel', 'bg-white'];
  return {
    dx: `${Math.round(Math.cos(angle) * dist)}px`,
    dy: `${Math.round(Math.sin(angle) * dist + 10)}px`,
    rot: `${(i % 2 ? 1 : -1) * 140}deg`,
    color: colors[i % colors.length],
    delay: `${(i % 4) * 25}ms`,
  };
});

/** The big ✓ after a purchase. */
export default function Receipt({ sale, title = 'Paid', note, children }) {
  return (
    <div className="flex flex-col items-center gap-3 py-4 text-center">
      <div className="relative grid size-24 place-items-center">
        <span aria-hidden className="motion-ripple pointer-events-none absolute size-20 rounded-full border-2 border-gain/50" />
        <span aria-hidden className="motion-ripple pointer-events-none absolute size-20 rounded-full border-2 border-gain/50" style={{ animationDelay: '160ms' }} />
        {SPARKS.map((s, idx) => (
          <span
            key={idx}
            aria-hidden
            className={`motion-spark pointer-events-none absolute size-2 rounded-full ${s.color}`}
            style={{ '--dx': s.dx, '--dy': s.dy, '--rot': s.rot, animationDelay: s.delay }}
          />
        ))}
        <span className="motion-spring-pop relative z-10 grid size-20 place-items-center rounded-full bg-gain/15 text-gain">
          <svg viewBox="0 0 36 36" className="size-10" fill="none" aria-hidden>
            <path
              d="M8 18.5L15 25.5L28 11.5"
              stroke="currentColor"
              strokeWidth="3.5"
              strokeLinecap="round"
              strokeLinejoin="round"
              className="motion-check-draw"
            />
          </svg>
        </span>
      </div>
      <p className="section-label motion-rise" style={{ animationDelay: '60ms' }}>{title}</p>
      <p className="display motion-rise text-[48px]" style={{ animationDelay: '100ms' }}>
        <AnimatedMoney cents={sale.total_cents} from={0} duration={520} />
      </p>
      <p className="motion-rise text-[16px] font-semibold" style={{ animationDelay: '140ms' }}>{sale.memo}</p>
      {note && <p className="motion-rise max-w-xs text-[15px] text-muted" style={{ animationDelay: '170ms' }}>{note}</p>}
      {children}
    </div>
  );
}
