import { useState } from 'react';
import { Check } from 'lucide-react';
import { ParentScreen, Phone, WalletScreen } from './mocks.jsx';
import { Container } from './Landing.jsx';

const ROLES = {
  parent: {
    tab: 'For parents',
    title: 'You set up the economy. Then you mostly watch it work.',
    points: [
      'Teach money with money they actually earned.',
      'Post chores and set allowances once; kinomy pays on schedule.',
      'Set the interest rate, the limits and what the store sells.',
      'See every payment in the family, like a bank statement.',
      'Approve chores and hand over store orders from one screen.',
    ],
    screen: <ParentScreen />,
    label: "Example: Alex's home screen, with chores to review, a store order to hand over, and each kid's balance.",
  },
  teen: {
    tab: 'For teens',
    title: 'Your money, your calls. It just isn’t real yet.',
    points: [
      'Earn your own money from chores and an allowance.',
      'Spend it however you want at the family store.',
      'Save it and watch interest show up on the first.',
      'Try the stock market without losing anything real.',
      'An app that looks like real finance software, because it works like it.',
    ],
    screen: <WalletScreen />,
    label: "Example: Sam's wallet, with $14.50 in cash and $5.00 in savings.",
  },
};

export default function Perspectives() {
  const [role, setRole] = useState('parent');
  const r = ROLES[role];
  return (
    <section id="parents" aria-labelledby="roles-title" className="scroll-mt-16 border-t border-line bg-surface-2/60">
      <Container className="py-20 lg:py-28">
        <div className="flex flex-wrap items-end justify-between gap-6">
          <h2 id="roles-title" className="display max-w-[15ch] text-[clamp(34px,5vw,56px)] leading-[1]">Two apps in one, depending on who&rsquo;s holding it.</h2>
          <div role="tablist" aria-label="Whose view" className="flex rounded-md border border-line bg-surface p-1">
            {Object.entries(ROLES).map(([k, v]) => (
              <button key={k} type="button" role="tab" id={`role-${k}`} aria-selected={role === k} aria-controls="role-panel"
                onClick={() => setRole(k)}
                className={`h-10 rounded-[9px] px-5 text-[15px] font-semibold transition-colors duration-150 ${role === k ? 'bg-ink text-bg' : 'text-ink-2 hover:text-ink'}`}>
                {v.tab}
              </button>
            ))}
          </div>
        </div>

        <div id="role-panel" role="tabpanel" aria-labelledby={`role-${role}`}
          className="mt-12 grid items-center gap-12 lg:grid-cols-[minmax(0,1fr)_minmax(0,0.8fr)] lg:gap-20">
          <div key={role} className="animate-rise flex flex-col gap-6">
            <h3 className="title max-w-[22ch] text-[28px] sm:text-[32px]">{r.title}</h3>
            <ul className="flex flex-col">
              {r.points.map((p) => (
                <li key={p} className="flex items-start gap-3 border-t border-line py-3.5 text-[16px] text-ink-2">
                  <Check className="mt-1 size-4 shrink-0 text-accent-text" aria-hidden />{p}
                </li>
              ))}
            </ul>
          </div>
          <Phone key={`${role}-phone`} label={r.label} className="animate-pop mx-auto w-[min(290px,72vw)]">{r.screen}</Phone>
        </div>
      </Container>
    </section>
  );
}
