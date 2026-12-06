import { ArrowUpRight, Plus } from 'lucide-react';
import { LINKS } from './data.js';
import { Bo, Container, btn } from './Landing.jsx';

/* Every claim here is something the code does today. See README and docs/decisions.md. */

const SAFEGUARDS = [
  ['A real ledger', 'Every cent moves through double-entry bookkeeping. Each transaction has to add up to zero, and the database checks it before saving.'],
  ['Balances that can’t drift', 'Balances only change through ledger entries, and entries can’t be edited after the fact. A kid’s balance can’t go below zero.'],
  ['A PIN on every payment', 'Paying, trading and approving chores all need a PIN. Five wrong tries locks it for 15 minutes.'],
  ['No double charges', 'Each payment carries a one-time key, so pressing Pay twice, or a flaky connection, can’t send money twice.'],
  ['Families kept apart', 'The database itself only lets you see your own family’s data, and money can never move between families.'],
  ['Built in public', 'The source code is on GitHub: the money rules, the database and the apps.'],
];

export function Trust() {
  return (
    <section aria-labelledby="trust-title" className="border-t border-line">
      <Container className="grid gap-12 py-20 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-20 lg:py-28">
        <div className="flex flex-col gap-5 lg:sticky lg:top-24 lg:self-start">
          <h2 id="trust-title" className="display text-[clamp(34px,5vw,56px)] leading-[1]">Built to take pretend money seriously.</h2>
          <p className="text-[17px] leading-[1.6] text-ink-2">
            The money isn&rsquo;t real, but the rules are. kinomy keeps its books the way a bank does, so a balance never
            surprises anyone and nobody can fake one from their phone.
          </p>
          <a href={LINKS.github} className={`${btn.text} text-[16px]`}>Read the source code <ArrowUpRight className="size-4" /></a>
        </div>
        <dl className="grid gap-x-10 sm:grid-cols-2">
          {SAFEGUARDS.map(([k, v], n) => (
            <div key={k} className="border-t border-line py-6">
              <dt className="flex items-baseline gap-3 text-[17px] font-semibold">
                <span className="money text-[13px] text-caramel">{String(n + 1).padStart(2, '0')}</span>{k}
              </dt>
              <dd className="mt-2 pl-8 text-[15px] leading-[1.6] text-ink-2">{v}</dd>
            </div>
          ))}
        </dl>
      </Container>
    </section>
  );
}

export function About() {
  return (
    <section aria-labelledby="about-title" className="border-t border-line bg-navy text-paper" data-theme="night">
      <Container className="grid items-center gap-10 py-20 md:grid-cols-[minmax(0,1fr)_auto] lg:py-24">
        <div className="flex max-w-[44rem] flex-col gap-6">
          <h2 id="about-title" className="text-[14px] font-semibold text-gold">Why kinomy exists</h2>
          <p className="display text-[clamp(28px,3.6vw,42px)] leading-[1.15] tracking-[-0.025em]">
            Money is something we&rsquo;re expected to understand before we&rsquo;ve ever had the chance to use it. kinomy
            gives families a place to practice.
          </p>
          <p className="max-w-[36rem] text-[16px] leading-[1.6] text-[#c4c9d5]">
            It&rsquo;s an independent project, not a bank or a startup with investors to please. There are no ads, and
            teens don&rsquo;t need an email address to join.
          </p>
        </div>
        <Bo pose="saving" size={200} className="mx-auto w-[150px] md:w-[200px]" />
      </Container>
    </section>
  );
}

const FAQ = [
  ['Is this real money?',
    'No. kinomy dollars only exist inside your family’s economy. There are no bank links, no cards, and no way to cash out. In the investing part, the prices are real; the money is not.'],
  ['How does a family economy work?',
    'A parent is the family bank, with an unlimited balance. Money enters when a parent pays an allowance, approves a chore, or sends some. Teens keep it in Cash, Savings and Investing, pay each other, and buy from the family store, and store money goes back to the bank.'],
  ['What can parents control?',
    'Allowances (weekly, every other week or monthly), chores and their prices, the family’s savings rate, a daily sending limit per kid, freezing a wallet, what the store sells and for how much, and per-kid investing settings: trading on or off, shorting on or off, and a cap. Parents can also show sign-in codes, reset PINs and remove a kid.'],
  ['Can siblings pay each other?',
    'Yes. Teens can send money to each other and request it, with a note. Each payment needs the sender’s PIN and counts toward their daily limit if a parent set one.'],
  ['How does simulated investing work?',
    'Teens buy and sell real crypto at live prices with kinomy money from their Cash. Stocks and ETFs aren’t switched on for every family yet. Orders can be market, limit or stop, and gains and losses land back in Cash. If a price feed goes quiet, nothing fills on stale prices, and the app says prices are delayed.'],
  ['Which devices can I use?',
    'The web app works in any modern browser, on phones, tablets and computers. A tablet can run the family register in its browser. Native iPhone and Android apps are in development and aren’t in the app stores yet.'],
  ['What happens when I join another family?',
    'Each family is a separate economy, with its own balances, history and PIN. Switch between them from the family menu. Money can’t move from one family to another.'],
  ['How do you handle family data?',
    'The database only shows each family its own data. Teens join without an email address. Chore photos are re-encoded with location data removed, and only your family can see them. Removing a kid deletes their personal data; the money they had goes back to the family bank.'],
];

export function Faq() {
  return (
    <section id="faq" aria-labelledby="faq-title" className="scroll-mt-16 border-t border-line">
      <Container className="grid gap-10 py-20 lg:grid-cols-[minmax(0,0.7fr)_minmax(0,1.3fr)] lg:gap-20 lg:py-28">
        <div className="flex flex-col gap-4">
          <h2 id="faq-title" className="display text-[clamp(34px,5vw,56px)] leading-[1]">Questions</h2>
          <p className="text-[16px] text-ink-2">Something else? <a href={LINKS.issues} className={btn.text}>Ask on GitHub</a></p>
        </div>
        <div className="border-b border-line">
          {FAQ.map(([q, a]) => (
            <details key={q} className="group border-t border-line">
              <summary className="flex cursor-pointer list-none items-center justify-between gap-6 py-5 text-[17px] font-semibold marker:hidden [&::-webkit-details-marker]:hidden">
                {q}
                <Plus aria-hidden className="size-5 shrink-0 text-muted transition-transform duration-200 group-open:rotate-45" />
              </summary>
              <p className="max-w-[40rem] pb-6 text-[16px] leading-[1.65] text-ink-2">{a}</p>
            </details>
          ))}
        </div>
      </Container>
    </section>
  );
}
