import { useSyncExternalStore } from 'react';
import { Container } from './Landing.jsx';

/**
 * "Every family can have its own economy": where money comes from and where
 * it can go, drawn as a small map. A few coins travel the paths unless the
 * visitor prefers reduced motion.
 */
export default function Economy() {
  const motion = useSyncExternalStore(subscribeMotion, motionOk, () => false);

  const points = [
    ['Parents make the money.', 'A parent is the family bank. Money only enters the economy when a parent pays an allowance, approves a chore or sends some. The bank never runs out, so there is nothing to fund.'],
    ['Teens earn it, then decide.', 'Each teen gets a wallet, a savings account and an investing account. What happens next is up to them: spend it, save it, send it to a sibling, or try the market.'],
    ['Spending closes the loop.', 'When a teen buys something from the family store, the money goes back to the bank. Interest on savings comes from the bank too. Nothing leaks out to the real world.'],
  ];

  return (
    <section aria-labelledby="economy-title" className="scroll-mt-16 border-t border-line bg-surface-2/60">
      <Container className="py-20 lg:py-28">
        <h2 id="economy-title" className="display max-w-[16ch] text-[clamp(34px,5vw,56px)] leading-[1]">Every family can have its own economy.</h2>
        <div className="mt-12 grid items-center gap-12 lg:grid-cols-[minmax(0,1.35fr)_minmax(0,1fr)] lg:gap-16">
          <figure className="rounded-xl border border-line bg-surface p-4 sm:p-6">
            <div className="hidden sm:block"><EconomyMap motion={motion} /></div>
            <StackedMap />
            <figcaption className="sr-only">
              The family bank, run by parents, pays allowances, chore money and interest into teen wallets. Teens pay each
              other, move money into savings, invest, and buy from the family store. Store purchases go back to the bank.
            </figcaption>
          </figure>
          <ol className="flex flex-col">
            {points.map(([title, body], n) => (
              <li key={title} className="grid grid-cols-[2.25rem_1fr] gap-x-3 border-t border-line py-6 first:border-t-0 first:pt-0">
                <span className="money pt-0.5 text-[14px] font-semibold text-caramel">0{n + 1}</span>
                <div>
                  <h3 className="text-[18px] font-semibold">{title}</h3>
                  <p className="mt-1.5 text-[15px] leading-[1.6] text-ink-2">{body}</p>
                </div>
              </li>
            ))}
          </ol>
        </div>
      </Container>
    </section>
  );
}

const MOTION_QUERY = '(prefers-reduced-motion: no-preference)';
const motionOk = () => matchMedia(MOTION_QUERY).matches;
function subscribeMotion(cb) {
  const q = matchMedia(MOTION_QUERY);
  q.addEventListener('change', cb);
  return () => q.removeEventListener('change', cb);
}

function Arrow({ children }) {
  return (
    <div className="flex items-center gap-3 py-2 pl-[22px]">
      <span className="h-8 border-l-2 border-dashed border-line-strong" />
      <span className="text-[13px] font-semibold text-muted">{children}</span>
    </div>
  );
}

function Node({ children, className = '' }) {
  return <div className={`flex items-center gap-3 rounded-md border border-line-strong bg-surface px-3 py-2.5 ${className}`}>{children}</div>;
}

/** The same map for narrow screens, top to bottom. */
function StackedMap() {
  return (
    <div aria-hidden className="flex flex-col sm:hidden">
      <Node className="border-navy bg-navy text-paper">
        <span className="grid size-[44px] place-items-center rounded-full border border-dashed border-gold font-display text-[24px] text-cream">∞</span>
        <span><span className="block text-[15px] font-semibold">Family bank</span><span className="text-[13px] opacity-75">Run by parents</span></span>
      </Node>
      <Arrow>Allowance, chores and interest</Arrow>
      <div className="grid grid-cols-2 gap-2">
        {[['Sam', '#1f8a70'], ['Jamie', '#b8642a']].map(([n, c]) => (
          <Node key={n}><span className="grid size-8 place-items-center rounded-full text-[14px] font-bold text-white" style={{ background: c }}>{n[0]}</span><span className="text-[14px] font-semibold">{n}&rsquo;s wallet</span></Node>
        ))}
      </div>
      <p className="py-1.5 text-center text-[12px] font-semibold text-muted">⇄ Pay and request</p>
      <Arrow>Spend, save and invest</Arrow>
      <div className="grid grid-cols-3 gap-2 text-center">
        {[['Savings', 'Earns interest'], ['Investing', 'Real prices'], ['Family store', 'Real treats']].map(([t, d]) => (
          <div key={t} className="rounded-md border border-line-strong bg-surface px-2 py-2.5"><p className="text-[13px] font-semibold">{t}</p><p className="text-[11.5px] text-muted">{d}</p></div>
        ))}
      </div>
      <Arrow>Store money goes back to the bank</Arrow>
    </div>
  );
}

const PATHS = {
  toSam: 'M168 182 C 260 150, 300 118, 382 118',
  toJamie: 'M168 238 C 260 270, 300 302, 382 302',
  samToSavings: 'M470 112 C 540 90, 580 74, 660 74',
  samToInvest: 'M470 128 C 560 150, 590 210, 660 210',
  jamieToStore: 'M470 308 C 560 330, 590 346, 660 346',
  storeToBank: 'M760 382 C 700 430, 260 440, 130 286',
  interest: 'M140 146 C 240 30, 560 18, 660 58',
};

function EconomyMap({ motion }) {
  return (
    <svg viewBox="0 -14 860 470" className="h-auto w-full" aria-hidden="true" fontFamily="Inter, sans-serif">
      <defs>
        <marker id="arrow" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
          <path d="M0 0 L10 5 L0 10 z" fill="var(--k-line-strong)" />
        </marker>
      </defs>

      {/* paths */}
      <g fill="none" strokeWidth="2" stroke="var(--k-line-strong)">
        <path id="p-sam" d={PATHS.toSam} markerEnd="url(#arrow)" />
        <path id="p-jamie" d={PATHS.toJamie} markerEnd="url(#arrow)" />
        <path id="p-save" d={PATHS.samToSavings} markerEnd="url(#arrow)" />
        <path id="p-invest" d={PATHS.samToInvest} markerEnd="url(#arrow)" />
        <path id="p-store" d={PATHS.jamieToStore} markerEnd="url(#arrow)" />
        <path id="p-back" d={PATHS.storeToBank} strokeDasharray="5 6" markerEnd="url(#arrow)" />
        <path d={PATHS.interest} strokeDasharray="5 6" markerEnd="url(#arrow)" />
        <path d="M426 166 L426 254" markerEnd="url(#arrow)" markerStart="url(#arrow)" />
      </g>

      {/* path labels */}
      <g fontSize="15" fontWeight="600" fill="var(--k-muted)">
        <text x="232" y="128">Allowance</text>
        <text x="232" y="146">and chores</text>
        <text x="440" y="214">Pay and request</text>
        <text x="300" y="22">Interest, paid monthly</text>
        <text x="330" y="446">Store money goes back to the bank</text>
      </g>

      {/* the bank */}
      <g>
        <circle cx="112" cy="210" r="80" fill="#101b36" />
        <circle cx="112" cy="210" r="70" fill="none" stroke="#eac261" strokeWidth="2" strokeDasharray="2 5" />
        <text x="112" y="222" textAnchor="middle" fontSize="54" fontWeight="700" fill="#fff3d6" fontFamily="Bricolage, Inter, sans-serif">∞</text>
        <text x="112" y="320" textAnchor="middle" fontSize="18" fontWeight="700" fill="var(--k-ink)">Family bank</text>
        <text x="112" y="340" textAnchor="middle" fontSize="15" fill="var(--k-muted)">Run by parents</text>
      </g>

      {/* wallets */}
      {[['Sam', 118, '#1f8a70'], ['Jamie', 302, '#b8642a']].map(([name, y, color]) => (
        <g key={name}>
          <circle cx="426" cy={y} r="44" fill="var(--k-surface)" stroke="var(--k-line-strong)" strokeWidth="2" />
          <circle cx="426" cy={y} r="30" fill={color} />
          <text x="426" y={y + 8} textAnchor="middle" fontSize="22" fontWeight="700" fill="#fff">{name[0]}</text>
          <text x="426" y={y + (y < 200 ? -56 : 66)} textAnchor="middle" fontSize="16" fontWeight="700" fill="var(--k-ink)">{name}&rsquo;s wallet</text>
        </g>
      ))}

      {/* destinations */}
      {[['Savings', 'Earns interest', 74], ['Investing', 'Real prices', 210], ['Family store', 'Real treats', 346]].map(([t, s, y]) => (
        <g key={t}>
          <rect x="664" y={y - 30} width="180" height="60" rx="12" fill="var(--k-surface)" stroke="var(--k-line-strong)" strokeWidth="1.5" />
          <text x="682" y={y - 4} fontSize="17" fontWeight="700" fill="var(--k-ink)">{t}</text>
          <text x="682" y={y + 16} fontSize="14" fill="var(--k-muted)">{s}</text>
        </g>
      ))}

      {/* coins on the move */}
      {motion && [['#p-sam', 0], ['#p-jamie', 1.4], ['#p-save', 2.6], ['#p-store', 3.4], ['#p-back', 4.6]].map(([href, begin]) => (
        <circle key={href} r="7" fill="#eac261" stroke="#a95b1c" strokeWidth="1.5" opacity="0">
          <animateMotion dur="2.4s" begin={`${begin}s;${href.slice(1)}-a.end+4s`} id={`${href.slice(1)}-a`} fill="freeze" keyPoints="0;1" keyTimes="0;1" calcMode="spline" keySplines="0.4 0 0.2 1">
            <mpath href={href} />
          </animateMotion>
          <animate attributeName="opacity" values="0;1;1;0" keyTimes="0;0.1;0.85;1" dur="2.4s" begin={`${begin}s;${href.slice(1)}-a.end+4s`} />
        </circle>
      ))}
    </svg>
  );
}
