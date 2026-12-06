// The Park family: the one fictional family every preview on the public site
// uses, so the numbers agree everywhere. Sam's week below ends at the same
// balances the local demo seed (scripts/seed-demo.js) produces:
// $14.50 cash and $5.00 in savings.
//
//   Alex: parent, runs the family bank
//   Sam and Jamie: teens, $15.00 allowance every Friday

export const FAMILY = 'Park';
export const SAVINGS_RATE = '4.00%';

/** Sam's week, oldest first. `balance` is Sam's cash after the line. */
export const WEEK = [
  {
    id: 'allowance', day: 'Fri', title: 'Weekly allowance', who: 'From Alex', cents: 1500, balance: 1500,
    step: 'Alex sets an allowance once.',
    detail: 'Fifteen dollars every Friday. kinomy pays it on schedule from the family bank, and Sam gets a notification.',
  },
  {
    id: 'chore', day: 'Sat', title: 'Wash the car', who: 'Chore, approved by Alex', cents: 1000, balance: 2500,
    step: 'Sam washes the car. Alex approves it.',
    detail: 'Alex posted the chore for $10. Sam marks it done and adds a photo. Alex checks the car, enters a PIN, and the money lands.',
  },
  {
    id: 'savings', day: 'Sat', title: 'Moved to Savings', who: `Earns ${SAVINGS_RATE} a year`, cents: -500, balance: 2000,
    step: 'Sam puts $5 away.',
    detail: 'Savings is its own account. It earns the interest rate Alex picked for the family, worked out daily and paid on the 1st.',
  },
  {
    id: 'store', day: 'Sun', title: 'Family store', who: 'Snack from the pantry', cents: -250, balance: 1750,
    step: 'Sam buys a snack from the family store.',
    detail: 'Alex stocks the store with real things: snacks, screen time, picking Friday dinner. Sam pays from a phone or with a QR code at the register.',
  },
  {
    id: 'send', day: 'Sun', title: 'To Jamie', who: 'Movie ticket', cents: -300, balance: 1450,
    step: 'Sam pays Jamie back.',
    detail: 'Jamie covered Sam’s movie ticket. Sam sends $3 with a note. Like every payment, it needs Sam’s PIN.',
  },
];

export const CASH = 1450;
export const SAVINGS = 500;

export const STORE = [
  { emoji: '🍪', name: 'Snack from the pantry', cents: 250 },
  { emoji: '🎮', name: 'Extra hour of screen time', cents: 400 },
  { emoji: '🍕', name: 'Pick Friday dinner', cents: 800, left: 4 },
  { emoji: '🧺', name: 'Skip one chore', cents: 600, left: 2 },
];

export const CHORES = [
  { title: 'Wash the car', who: 'Sam', cents: 1000, status: 'review' },
  { title: 'Mow the front lawn', who: 'Jamie', cents: 1200, status: 'review' },
  { title: 'Walk Biscuit', who: 'Jamie', cents: 250, status: 'open', repeat: 'Every day' },
  { title: 'Take out the recycling', who: 'Anyone', cents: 300, status: 'open', repeat: 'Tuesdays' },
];

export const usd = (cents) =>
  `$${(Math.abs(cents) / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
export const signed = (cents) => (cents > 0 ? `+${usd(cents)}` : cents < 0 ? `−${usd(cents)}` : usd(0));

export const LINKS = {
  app: '/app',
  signUp: '/app/sign-up',
  signIn: '/app/sign-in',
  kidLogin: '/app/kid-login',
  github: 'https://github.com/Home-Economy/kinomy',
  issues: 'https://github.com/Home-Economy/kinomy/issues',
  docs: 'https://github.com/Home-Economy/kinomy#readme',
  license: 'https://github.com/Home-Economy/kinomy/blob/main/LICENSE',
};

/** Every answer is something the code does today. See README and docs/decisions.md. */
export const FAQ = [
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
  ['Is kinomy open source?',
    'Yes. The code for the server, the database, the web app and the phone apps is on GitHub under the GNU AGPL v3.0. You can read it, run your own copy for your family, and change it. If you run a changed version for other people, you share your changes under the same licence.'],
  ['How do you handle family data?',
    'The database only shows each family its own data. Teens join without an email address. Chore photos are re-encoded with location data removed, and only your family can see them. Removing a kid deletes their personal data; the money they had goes back to the family bank.'],
];
