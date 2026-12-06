import { ApproveSheet, ChoresPanel, ControlsPanel, DeskPreview, PaySheet, PayCode, Preview, Receipt, SavingsSheet, StoreGrid } from './mocks.jsx';
import { Bo, Container } from './Landing.jsx';

/** The six things families do in kinomy, each shown the way it looks in the app. */
export default function Features() {
  return (
    <section id="features" aria-label="Features" className="scroll-mt-16">
      <Earn />
      <Spend />
      <SaveAndSend />
      <Invest />
      <Controls />
    </section>
  );
}

function Kicker({ children }) {
  return <p className="text-[14px] font-semibold text-caramel">{children}</p>;
}

function Copy({ kicker, title, children, id }) {
  return (
    <div className="flex max-w-[30rem] flex-col gap-4">
      <Kicker>{kicker}</Kicker>
      <h2 id={id} className="display text-[clamp(32px,4.4vw,50px)] leading-[1.02]">{title}</h2>
      <div className="flex flex-col gap-3 text-[16.5px] leading-[1.6] text-ink-2">{children}</div>
    </div>
  );
}

function Frame({ className = '', children }) {
  return <div className={`rounded-xl bg-navy p-2 shadow-lift ${className}`}>{children}</div>;
}

function Earn() {
  return (
    <div className="border-t border-line">
      <Container className="grid items-center gap-12 py-20 lg:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)] lg:gap-16 lg:py-28">
        <Copy kicker="Earn" title="A little work goes a long way." id="earn-title">
          <p>Post a chore with a price. Give it to one kid, or leave it open for whoever claims it first. It can repeat every day or on the days you pick.</p>
          <p>When it&rsquo;s done, they mark it done and can add a photo. You approve it with your PIN and they&rsquo;re paid on the spot. Not quite done? Send it back with a note.</p>
        </Copy>
        <div className="relative sm:mt-28 lg:mt-24">
          <Frame className="grid gap-2 sm:grid-cols-[1.3fr_1fr]">
            <Preview label="Example: a parent's chore list with two chores waiting for review." className="rounded-[14px]"><ChoresPanel /></Preview>
            <Preview label="Example: approving Wash the car with a PIN pays Sam $10.00." className="rounded-[14px]"><ApproveSheet /></Preview>
          </Frame>
          <Bo pose="chores" size={140} className="absolute -top-[126px] left-6 hidden w-[140px] sm:block" />
        </div>
      </Container>
    </div>
  );
}

function Spend() {
  return (
    <div className="border-t border-line bg-surface-2/60">
      <Container className="grid items-center gap-12 py-20 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,0.9fr)] lg:gap-16 lg:py-28">
        <div className="order-2 lg:order-1">
          <Frame className="grid gap-2 sm:grid-cols-[1.45fr_1fr]">
            <Preview label="Example: the Park family store, as a teen sees it." className="rounded-[14px]"><StoreGrid /></Preview>
            <Preview label="Example: a teen's one-time pay code for the register." className="rounded-[14px]"><PayCode /></Preview>
          </Frame>
        </div>
        <div className="order-1 lg:order-2">
          <Copy kicker="Spend" title="The family store is open." id="spend-title">
            <p>Stock it with whatever your family already trades in: snacks, screen time, picking Friday&rsquo;s dinner, a late night. Set the price and how many there are.</p>
            <p>Teens buy from their phone, or pay at your register with a one-time QR code or a request to their phone. With the iPhone app, the register also takes tap cards. Refunds go straight back.</p>
          </Copy>
        </div>
      </Container>
    </div>
  );
}

function SaveAndSend() {
  return (
    <div className="border-t border-line">
      <Container className="grid gap-x-12 gap-y-20 py-20 md:grid-cols-2 lg:gap-x-20 lg:py-28">
        <article aria-labelledby="save-title" className="flex flex-col gap-8">
          <Copy kicker="Save" title="Make tomorrow worth saving for." id="save-title">
            <p>Savings is its own account, apart from spending money. It earns the yearly rate you set for the family, worked out every day and paid on the first of the month.</p>
          </Copy>
          <Frame className="max-w-[400px]">
            <Preview label="Example: Sam's savings, $5.00 earning 4% a year." className="rounded-[14px]"><SavingsSheet /></Preview>
          </Frame>
        </article>
        <article aria-labelledby="send-title" className="flex flex-col gap-8 md:pt-24">
          <Copy kicker="Send" title="Pay your brother back." id="send-title">
            <p>Send money to anyone in the family, or ask for it. Add a note. Every payment needs a PIN, and you can set a daily limit for each kid.</p>
          </Copy>
          <div className="flex max-w-[400px] flex-col gap-0">
            <Frame>
              <Preview label="Example: Sam pays Jamie $3.00 for a movie ticket." className="rounded-[14px]"><PaySheet /></Preview>
            </Frame>
            <Receipt title="Payment sent" className="mx-6 -mt-1 rounded-b-none border-x border-line shadow-lift"
              lines={[['To', 'Jamie'], ['Note', 'Movie ticket'], ['From cash', '$3.00']]}
              total={['Sam’s cash now', '$14.50']} />
          </div>
        </article>
      </Container>
    </div>
  );
}

function Invest() {
  return (
    <div data-theme="night" className="bg-bg text-ink">
      <Container className="grid items-center gap-12 py-20 lg:grid-cols-[minmax(0,0.85fr)_minmax(0,1.15fr)] lg:gap-16 lg:py-28">
        <div className="flex flex-col gap-6">
          <Copy kicker="Invest" title="The market is real. The money isn’t." id="invest-title">
            <p>Teens buy and sell real crypto, and in families where stock trading is on, US stocks and ETFs. Prices come from the market. The money is kinomy money, so a bad call costs nothing but pride.</p>
            <p>They get a proper trading desk: candle charts, indicators, drawing tools, watchlists, and market, limit and stop orders. When a price feed stalls, orders wait and the app says prices are delayed.</p>
          </Copy>
          <ul className="flex flex-col gap-2 border-t border-line pt-5 text-[14px] text-ink-2">
            <li className="flex gap-2"><span aria-hidden className="text-gold">—</span>No leaderboards for trading the most. The family leaderboard ranks return, not activity.</li>
            <li className="flex gap-2"><span aria-hidden className="text-gold">—</span>Parents can turn trading or shorting off, and cap how much goes in.</li>
          </ul>
        </div>
        <div className="relative">
          <Preview label="Illustration of the trading desk: a candle chart, a position summary and an order ticket. Not real prices." className="rounded-xl border border-line">
            <DeskPreview />
          </Preview>
          <p className="mt-3 text-[12px] text-muted">Illustration. The chart shape is made up; in the app it&rsquo;s the real price history.</p>
        </div>
      </Container>
    </div>
  );
}

function Controls() {
  const list = [
    ['Allowances', 'Weekly, every other week or monthly, per kid.'],
    ['Interest', 'One savings rate for the whole family.'],
    ['Limits', 'A daily sending limit for each kid.'],
    ['Freeze', 'Pause a wallet. Money can still come in.'],
    ['Investing', 'Trading on or off, shorting on or off, and a cap.'],
    ['Sign-in', 'Show a sign-in code, reset a PIN, sign a kid out everywhere.'],
  ];
  return (
    <div className="border-t border-line">
      <Container className="grid items-start gap-12 py-20 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] lg:gap-16 lg:py-28">
        <div className="flex flex-col gap-10">
          <Copy kicker="Parent controls" title="Your family. Your rules." id="controls-title">
            <p>You decide how money enters the economy and how fast it can leave. You can see every payment in the family, the same way a bank would. You don&rsquo;t have to approve every snack.</p>
          </Copy>
          <dl className="grid gap-x-8 gap-y-5 sm:grid-cols-2">
            {list.map(([k, v]) => (
              <div key={k} className="border-t border-line pt-3">
                <dt className="text-[15px] font-semibold">{k}</dt>
                <dd className="mt-0.5 text-[14px] leading-snug text-muted">{v}</dd>
              </div>
            ))}
          </dl>
        </div>
        <Frame className="max-w-[420px] lg:mt-8 lg:justify-self-end">
          <Preview label="Example: the controls a parent sees for Sam." className="rounded-[14px]"><ControlsPanel /></Preview>
        </Frame>
      </Container>
    </div>
  );
}
