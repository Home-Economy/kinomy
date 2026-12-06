import { useRef, useState } from 'react';
import { CASH, SAVINGS, WEEK, signed, usd } from './data.js';
import { ApproveSheet, ChoresPanel, ControlsPanel, PaySheet, PayCode, Preview, SavingsSheet, StoreGrid } from './mocks.jsx';
import { Container } from './Landing.jsx';

/**
 * "One week in Sam's wallet": a statement whose lines are tabs. Picking a line
 * shows the part of the app that made it happen.
 */
export default function Week() {
  const [active, setActive] = useState(WEEK[1].id);
  const tabs = useRef([]);
  const i = WEEK.findIndex((w) => w.id === active);
  const line = WEEK[i];

  function onKey(e) {
    const d = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
    if (e.key === 'Home' || e.key === 'End' || d) {
      e.preventDefault();
      const next = e.key === 'Home' ? 0 : e.key === 'End' ? WEEK.length - 1 : (i + d + WEEK.length) % WEEK.length;
      setActive(WEEK[next].id);
      tabs.current[next]?.focus();
    }
  }

  return (
    <section id="how" aria-labelledby="week-title" className="scroll-mt-16 border-t border-line">
      <Container className="py-20 lg:py-28">
        <div className="grid gap-6 lg:grid-cols-[1fr_1fr] lg:gap-16">
          <h2 id="week-title" className="display text-[clamp(34px,5vw,56px)] leading-[1]">One week in<br />Sam&rsquo;s wallet.</h2>
          <p className="max-w-[34rem] self-end text-[17px] leading-[1.6] text-ink-2">
            Money comes in when Sam earns it, and goes out when Sam decides. Every line below is something kinomy does
            today. Pick one to see who did what, and where in the app it happened.
          </p>
        </div>

        <div className="mt-12 grid items-start gap-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] lg:gap-12">
          {/* The statement */}
          <div className="receipt-edge rounded-t-lg border border-b-0 border-line bg-surface pb-6 shadow-lift">
            <div className="flex items-baseline justify-between gap-4 border-b border-dashed border-line-strong px-5 pt-5 pb-4 sm:px-7">
              <div>
                <p className="text-[12px] font-semibold tracking-[0.08em] text-muted uppercase">Statement · Cash</p>
                <p className="title mt-1 text-[20px]">Sam Park, this week</p>
              </div>
              <p className="text-right text-[12px] text-muted">Balance<br /><span className="money text-[15px] font-semibold text-ink">{usd(CASH)}</span></p>
            </div>
            <div role="tablist" aria-label="This week's lines" aria-orientation="vertical" onKeyDown={onKey} className="flex flex-col px-2 py-2 sm:px-4">
              {WEEK.map((w, n) => {
                const on = w.id === active;
                return (
                  <button key={w.id} ref={(el) => { tabs.current[n] = el; }} type="button" role="tab" id={`week-tab-${w.id}`}
                    aria-selected={on} aria-controls="week-panel" tabIndex={on ? 0 : -1} onClick={() => setActive(w.id)}
                    className={`grid grid-cols-[2.5rem_minmax(0,1fr)_auto] items-baseline gap-x-3 rounded-md px-3 py-3 text-left transition-colors duration-150 sm:grid-cols-[3rem_minmax(0,1fr)_5.5rem_5.5rem] ${on ? 'bg-accent-soft' : 'hover:bg-surface-2'}`}>
                    <span className="text-[13px] font-semibold text-muted">{w.day}</span>
                    <span className="min-w-0">
                      <span className="block truncate text-[15px] font-semibold">{w.title}</span>
                      <span className="block truncate text-[13px] text-muted">{w.who}</span>
                    </span>
                    <span className={`money text-right text-[15px] font-semibold ${w.cents > 0 ? 'text-gain' : ''}`}>{signed(w.cents)}</span>
                    <span className="money hidden text-right text-[14px] text-muted sm:block">{usd(w.balance)}</span>
                  </button>
                );
              })}
            </div>
            <div className="mx-5 flex flex-wrap justify-between gap-2 border-t border-dashed border-line-strong pt-4 text-[14px] sm:mx-7">
              <span>Cash <span className="money ml-1 font-semibold">{usd(CASH)}</span></span>
              <span>Savings <span className="money ml-1 font-semibold">{usd(SAVINGS)}</span></span>
              <span className="text-muted">Example family</span>
            </div>
          </div>

          {/* What happened in the app */}
          <div id="week-panel" role="tabpanel" aria-labelledby={`week-tab-${line.id}`} className="flex flex-col gap-5 lg:sticky lg:top-24">
            <div key={line.id} className="animate-rise flex flex-col gap-2">
              <p className="text-[13px] font-semibold text-muted">Step {i + 1} of {WEEK.length}</p>
              <h3 className="title text-[26px]">{line.step}</h3>
              <p className="max-w-[32rem] text-[16px] leading-[1.6] text-ink-2">{line.detail}</p>
            </div>
            <div key={`${line.id}-ui`} className="animate-rise overflow-hidden rounded-xl border border-navy/10 bg-navy p-2 shadow-lift">
              <StepScreen id={line.id} />
            </div>
          </div>
        </div>
      </Container>
    </section>
  );
}

function StepScreen({ id }) {
  const frame = 'rounded-[14px]';
  switch (id) {
    case 'allowance':
      return <Preview label="Example: Alex's controls for Sam, with a $15.00 allowance every Friday." className={frame}><ControlsPanel /></Preview>;
    case 'chore':
      return (
        <div className="grid gap-2 sm:grid-cols-[1.25fr_1fr]">
          <Preview label="Example: Alex's chore list, with Wash the car waiting for review." className={frame}><ChoresPanel compact /></Preview>
          <Preview label="Example: Alex enters a PIN to approve and pay Sam $10.00." className={frame}><ApproveSheet /></Preview>
        </div>
      );
    case 'savings':
      return <Preview label="Example: Sam moves $5.00 from Cash to Savings." className={frame}><SavingsSheet /></Preview>;
    case 'store':
      return (
        <div className="grid gap-2 sm:grid-cols-[1.4fr_1fr]">
          <Preview label="Example: the Park family store, with snacks, screen time and more." className={frame}><StoreGrid /></Preview>
          <Preview label="Example: a one-time pay code for the family register." className={frame}><PayCode /></Preview>
        </div>
      );
    default:
      return <Preview label="Example: Sam pays Jamie $3.00 for a movie ticket." className={frame}><PaySheet /></Preview>;
  }
}
