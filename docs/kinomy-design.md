# kinomy: Design

*Name: **kinomy** (kin + economy). Mascot: **Bo the bull** (caramel; "bull market"). Color scheme: **Cobalt** (deep navy + blue).*
*Status: draft for approval, 2026-12-03*

---

## 1. What this is and why

A mobile-first app (iPhone + Android, plus a web app) that runs a **pretend-money economy inside a family**. Parents are the central bank. Teens earn money doing chores, get an allowance, spend it at the family store, send it to siblings, save it for interest, and invest it in real stocks and crypto at real prices.

**Why:** to teach teens how money actually works by letting them *use* it in a setting that feels real: earning, spending, saving, paying people, and investing (including losing money). It also gets chores done. It should feel like using Cash App, Square, and Robinhood / Robinhood Legend, not like a kids' sticker chart.

**Who uses it**
- **Parents:** run the family economy. Unlimited money. Create chores, set allowance and interest, run the store register, see everything.
- **Teens (target age 13–15):** each has their own phone and account. Earn, spend, send, save, trade.

**What success looks like**
- A 14-year-old opens it and it looks and feels like a real fintech app.
- Balances are always correct and can't be faked.
- Families other than ours can sign up and run their own economy without help.

## 2. Goals, non-goals, anti-goals

**Goals**
- Multi-family product: any family can sign up; families are fully isolated from each other.
- Wallet + instant sibling payments + payment requests (Cash App style).
- Chores, allowance, savings with interest.
- Parent-only store with a Square/Stripe-style register, NFC card tap-to-pay (optional per family).
- Realistic trading: real stocks (long and short; market/limit/stop orders) and real crypto (long only, 24/7).
- Robinhood-style mobile trading UI; Robinhood Legend-style web trading desk.

**Non-goals (not in this app)**
- Real money of any kind: no deposits, cash-outs, cards, or bank links.
- Real crypto wallets: no sending or receiving crypto, no addresses.
- Kids running their own stores or registers.
- A "little kid" mode for young children (may revisit later).
- Options, futures, or leveraged long positions.

**Anti-goals (would make it a failure even if it "works")**
- Looks or feels childish.
- Balances drift, double-spend, or can be manipulated from a client.
- Anything that turns pretend money into real money (this would make it a regulated money transmitter).
- One family able to see another family's data.

## 3. Constraints and things we found

- **Pretend money only.** Holding or moving real money between users would require money-transmitter licensing and a bank partner. Parents "backing" the pretend money outside the app (e.g., paying out real cash) is their own business; the app never touches it.
- **Apple Tap to Pay on iPhone can't be used.** It only accepts real payment cards through a payment processor. Instead, the register phone **reads NFC cards/stickers** (cheap NTAG cards), which iPhone and Android can both do.
- **iPhones can't act as a tap-to-pay card for an app like this.** Teens without a card pay at the register by **QR code** or by approving a **payment request** on their own phone.
- **Stock market data needs a license** to show to many users. 15-minute-delayed data is much cheaper than real-time. Crypto prices are available free from public exchange feeds (check each feed's terms).
- **Native iPhone apps require a Mac with Xcode.** The owner has a Mac; it'll be connected to the build session when iPhone work happens.
- **Teens are minors.** Collect the minimum personal data (no email or birthday required from teens), no ads, no tracking SDKs, and parents can delete a kid's data.

## 4. Approaches considered

| Approach | Trade-off | Decision |
|---|---|---|
| **A. One TypeScript codebase:** React Native (Expo) + Next.js + Supabase | Fastest to build, one language, iPhone builds in the cloud, slightly less native feel | Considered, not chosen |
| **B. Native apps:** Swift (iPhone) + Kotlin (Android) + separate web app, shared server | Most polished feel on each platform; client features are written up to three times | **Chosen by the owner** |
| C. Flutter + web | Good mobile UI, but Flutter's web output is weak for a pro trading desk | Dropped |

All approaches share the same server and ledger design.

## 5. Architecture

```
 iPhone app (Swift/SwiftUI)   Android app (Kotlin/Compose)   Web app (Vite + React)
            \                          |                         /
             \_________________________|________________________/
                                       |
                           Server: Express API + Clerk auth
            (Node.js + Express API, PostgreSQL + pg_cron, push worker)
                                       |
             ┌─────────────────────────┼──────────────────────────┐
        Ledger (all money)      Scheduled jobs             Price feeds
     server functions only   allowance, interest,   stocks (15-min delayed,
                             orders, margin checks   licensed), crypto (live)
```

**My calls (builder may revisit with reason):**
- **Backend (owner's choice):** Node.js + **Express** API, **PostgreSQL**, and **Clerk** for auth (Clerk has official Swift and Kotlin SDKs for sign-in). Apps and web talk only to the API over plain HTTP plus a realtime WebSocket. Scheduled jobs (chore occurrences, expiry, allowance, interest) run inside Postgres via **pg_cron** every 15 minutes as idempotent SQL functions; a separate Node worker delivers push notifications from an outbox. Postgres transactions are a good fit for a ledger.
- **SwiftUI** on iPhone, **Jetpack Compose** on Android, and a **Vite + React 19 + React Router 7** SPA (Tailwind CSS 4) on the web, served same-origin by the Express API.
- **Push:** APNs (iPhone) and FCM (Android).

### 5.1 The ledger (the most important part)

- **Every money movement is a double-entry ledger transaction:** each one has entries that sum to zero. Balances come from the ledger and are never edited directly.
- **Clients can never write money tables.** Every money action (send, pay chore, buy at store, trade, interest) is an API endpoint that checks permissions and balances and writes the ledger in **one database transaction**. Only the API can reach the database.
- **Every money request carries an idempotency key**, so a double-tap or retry can't charge twice.
- **Parents' "infinite money"** is a **family treasury account** that is allowed to go negative. Everything parents pay out comes from it, and everything kids spend at the store goes back into it. Each parent's screen shows "∞" instead of a balance. The treasury's running total shows how much money parents have "printed," which parents may find interesting.
- **Kids can never go below zero** in cash. A kid's shorting risk is covered by collateral (see 7.2).
- Money is stored as **integer cents**. Crypto and fractional share quantities are stored as fixed-precision decimals, never floats.

### 5.2 Accounts and families

- A **user** is a person with a login. A **family** is one economy. A **membership** links a user to a family with a role (parent or kid) and a **handle** (e.g. `$jake`), which is unique within that family.
- **A teen can belong to two families** (e.g., two households) with **completely separate balances, chores, and portfolios**. The app has a family switcher, like switching accounts. Parents in one family can't see anything from the other.
- Each kid membership owns accounts: **Cash**, **Savings**, and **Investing** (positions + short collateral).

## 6. Project 1: Core (build first)

**Sign-up and joining** (auth: **Clerk**; the Express API verifies Clerk session tokens)
- A parent signs up (Sign in with Apple, Google, or email), creates a family, and can invite a second parent.
- A teen joins by scanning a **QR invite** shown on a parent's phone. It's single-use and expires in 10 minutes. The teen signs up with Sign in with Apple/Google or a username + password (no email required). To join a second family, the logged-in teen scans that family's QR.
- Parents reset a kid's password, can sign a kid out everywhere, and can remove a kid and delete the kid's data.
- Later, for the web: sign in on the website by scanning a QR code with the signed-in phone.

**PIN (instead of an app lock)**
- Every member, parents included, sets a 4-digit PIN, like Cash App. It's required to send money, accept a request, pay at the store by QR/request, move money out of Savings, and trade. Face ID / fingerprint can stand in for it.
- The PIN is verified on the server inside each money action and stored as a slow hash. 5 wrong tries locks it for 15 minutes and notifies a parent. Parents can reset a kid's PIN.

**Wallet and payments (Cash App style)**
- A home screen with a big balance, Pay / Request buttons, and an activity feed.
- **Pay** anyone in the family by handle, with a note and emoji. Sibling payments are **instant, with no approval**.
- **Request** money from a sibling or parent. The other person approves or declines.
- **Parents:** the same UI with ∞ balance. They can send any amount to any kid, or **charge** a kid (e.g., a fine or a refund back).
- **Parent controls:** a per-kid daily send limit, and the ability to freeze a kid's wallet.
- Parents see all transactions in the family.

**Chores**
- Parents create chores: a title, a price, one-time or repeating (daily/weekly/custom days), and either **assigned** to a kid or **open** (first to claim gets it).
- Teen flow: claim (if open) → mark done (optional photo) → parent **approves** (auto-pays) or **sends back** with a note.
- Optional due dates. Missed chores just expire; no automatic penalties in v1.

**Allowance**
- Per-kid recurring allowance (amount + schedule, e.g. "$10 every Friday"), paid automatically from the treasury.

**Savings with interest**
- Each kid has a Savings account, and moving money between Cash and Savings is instant.
- The parent sets an annual rate per family. Interest is calculated daily and paid monthly (my call), with the payout shown in the feed.

**Notifications:** you got paid, money requested, chore approved/sent back, allowance arrived, interest paid.

**Look:** dark-first, clean, fintech-grade typography and motion. Each platform's own conventions (SwiftUI / Material 3) are applied consistently, and visual polish is a first-class requirement, not a later pass.

## 7. Later projects (decided, to be detailed in their own designs)

### 7.1 Project 2: Store, register, NFC
Detailed design: [superpowers/specs/2026-12-03-store-register-design.md](superpowers/specs/2026-12-03-store-register-design.md).

- **Only parents run the store.** Items have a name, emoji/photo, price, and optional stock count that goes down on each sale (∞ if unset).
- **Register app mode** on a parent's phone or tablet, Square/Stripe style, with two modes: an **items grid with a cart**, and a **keypad** to charge any amount.
- **Payment methods** (each family chooses whether to use NFC cards):
  - **NFC card/sticker:** the register reads the card's ID, which maps to a kid. Each card has a **per-tap spending cap**, and parents can **freeze** or replace a card from their phone.
  - **QR code:** the kid's app shows a pay code, and the register scans it.
  - **Payment request:** the register sends "Pay $2.00?" to the kid's phone for approval.
- A receipt in both feeds, plus a sales history for parents.
- The web register supports QR codes and requests only, because browsers mostly can't read NFC.

### 7.2 Project 3: Trading (stocks + crypto)
- **Stocks:** real companies and real prices (15-min delayed), fractional shares, and market / limit / stop orders. Market orders placed while the market is closed fill at the next open.
- **Fair fills with delayed data (my call):** a teen could watch real-time prices elsewhere and trade against our 15-minute-old price. To prevent that, an order is **filled at the market price as of the moment it was placed**, settled once the delayed feed reaches that moment (about 15 minutes later). The UI shows the order as "Filling…" until then.
- **Long and short.** There's no borrowing for longs (cash only). A short requires **collateral of 150%** of the position's value. If losses push collateral below a maintenance level (e.g., 120%), the position is **automatically bought back** (a margin call) so the kid never goes negative. There are no borrow fees in v1.
- Corporate actions: **stock splits must be applied** to positions. Dividends are not in v1.
- **Crypto:** real coins (e.g., BTC, ETH, SOL) with live prices, trading 24/7, fractional amounts, **long only, hold only** (no send/receive).
- **Parent controls per kid:** trading on/off, shorting on/off, a cap on how much of the kid's money can be invested.
- **Family leaderboard:** siblings ranked by portfolio return.
- **Mobile UI:** Robinhood-style, with a big animated price chart (1D/1W/1M/1Y/All), green/red theme, a portfolio value chart, holdings, a watchlist, and a clean buy/sell flow.

### 7.3 Project 4: Web
- **Parent dashboard:** manage family members, chores, allowance, interest, the store, cards, and controls, and view all activity.
- **Teen trading desk, Robinhood Legend style:** multi-chart layouts, indicators (moving averages, RSI, MACD, volume), drawing tools, watchlists, an order entry panel, positions and orders tables, and a dark pro look.
- Charting: TradingView's **Advanced Charts** library has indicators and drawing tools built in but requires applying to TradingView for access. The fallback is their free **Lightweight Charts** plus indicators we compute ourselves. The builder should apply early.

## 8. Left to the builder

- Market data vendor (must allow displaying delayed quotes to app users) and crypto feed.
- Database schema details, service boundaries, and the job runner.
- Exact chart libraries on iPhone/Android.
- The maintenance margin level, interest rounding, and how chore repetition handles time zones.
- Automated tests, especially around the ledger, which must have thorough tests (balances, concurrency, idempotency).

## 9. Open (not blocking Project 1)

- ~~App name~~ (decided: kinomy)
- **Business model** (free vs. a family subscription). This affects how much market-data cost is OK and whether in-app purchases are needed. It needs deciding before Project 3.
