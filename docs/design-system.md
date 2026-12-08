# kinomy design system

The visual language of the public site (`/`). It lives in code: the tokens are in `web/src/landing/landing.css` and
the components in `web/src/landing/`. This file explains the reasons behind them and how to use them.

> The web app (`/app`) does not use this system yet. A redesign of the app on these tokens was tried and reverted, so
> the app keeps its original Cobalt stylesheet (`web/src/index.css`). Sections below that describe app screens, the
> Night/Paper switch in Settings and the app's components are the plan for a later pass, not what ships today.

## Direction: "the family ledger"

kinomy is a family economy with simulated money. The design needs to feel like a calm, capable money app, the kind a
teen would be proud to use. It also has to make clear that a parent runs it and that none of it is real money.

- **Ledger, not casino.** Numbers carry the design. Money uses tabular figures, rows read like a statement, and
  receipts have a torn edge (`receipt-edge`) and dotted leaders (`leader`). There is no confetti, no slot-machine
  motion and no gradient "cards".
- **Cobalt and caramel.** Cobalt (`#315CEC`) is the one action color. Caramel (`#D9833F`, Bo's coat) is the warm brand
  accent, used sparingly: section labels on the public site, "sent back" chores, Bo.
- **Two rooms.** The app defaults to **Night**, a deep navy. The public site and the signed-out pages use
  **Paper**, a warm off-white. Anyone can switch the app to Paper or "Match device" in Settings → Appearance.
- **Bo is a guide, not decoration.** The caramel bull appears where a person needs encouragement or orientation:
  empty states, loading, onboarding, the wordmark. He never sits beside numbers he could be mistaken for.

## Color tokens

Every color is a CSS variable (`--k-*`), mapped into Tailwind with `@theme inline`. Components use semantic names
(`bg-surface`, `text-muted`), never hex values, so both themes work everywhere. Canvas-drawn UI (the trading chart)
reads the same variables through `web/src/lib/themeColors.js`.

| Token | Night | Paper | Use |
|---|---|---|---|
| `bg` | `#0d111b` | `#f8f7f2` | Page background |
| `surface` | `#151a26` | `#ffffff` | Cards, sections, sheets |
| `surface-2` | `#1d2331` | `#f1efe7` | Hover, insets, keys |
| `surface-3` | `#262d3e` | `#e8e5db` | Pressed, active keys |
| `line` / `line-strong` | `#232a39` / `#323a4d` | `#e5e2d7` / `#d3cfc1` | Dividers, borders |
| `control` | `#5f6982` | `#8e8979` | Form control borders (3:1 non-text contrast) |
| `ink` / `ink-2` / `muted` | `#f3f4f8` / `#c4c9d5` / `#8f98ac` | `#171b28` / `#3b4153` / `#646b7c` | Text, in three steps |
| `accent` | `#315cec` | `#315cec` | Primary buttons, selection |
| `accent-text` | `#8ea8ff` | `#2a52dd` | Links and accent text (AA on the background) |
| `gain` / `loss` | `#3fd68f` / `#ff7b7b` | `#0d7d4c` / `#c23434` | Money in and out, market moves |
| `warn` | `#f2b544` | `#8f5a00` | Frozen wallets, limits |
| `caramel` | `#e0914f` | `#9a5217` | Brand accent, "sent back" |

Fixed brand colors (the same in both themes): `navy #101b36`, `cobalt #315cec`, `bo #d9833f`, `cream #fff3d6`,
`gold #eac261`.

**Contrast.** Every text pair was checked against WCAG 2.2 AA (4.5:1 for body text, 3:1 for large text and UI
boundaries) in both themes. White on `accent` is 5.42:1.

**Color never carries meaning alone.** Money always shows a sign (`+$4.50`, `−$3.00`) through the `Money`
component. Status is a dot plus a word (`Status`). Chore states are words ("Waiting for review", "Paid"), not colors.

## Type

Two families, both self-hosted variable woff2 (`web/public/fonts`), preloaded, Latin subset:

- **Bricolage Grotesque** for display and titles (`display`, `title` utilities), at 92% width with tight tracking.
  It has character without being childish.
- **Inter** for everything else, including all numbers. `money` and `money-display` turn on tabular figures so
  columns of amounts line up and balances don't jitter as they change.

Scale: page titles 28 to 32px (`title`), the wallet balance 56 to 68px (`money-display`), body 15px, secondary
13px, labels 12 to 13px semibold. Section labels are sentence case. Nothing uses all-caps tracking.

## Shape, space and depth

- Radius scale: `xs 6`, `sm 8`, `md 12`, `lg 16`, `xl 22`. Buttons and inputs use `md`, cards and sections `lg`,
  sheets and the phone frame `xl`. Pills (`rounded-full`) are kept for avatars, dots and progress bars only.
- Sections are bordered surfaces (`border-line bg-surface`), not floating shadows. One shadow (`shadow-lift`)
  is used, for menus and popovers.
- Lists are divided rows (`divide-line`) inside one section, so a list reads like a statement.
- The app's content is at most 1080px wide. The trading desk uses the full width.

## Motion

Short and functional: `rise` (content entering, 220ms), `pop` (a badge or a check appearing), `sheet` (bottom
sheets on phones), `shake` (wrong PIN), `shimmer` (skeletons). The money map on the public site moves coins along its
paths. Under `prefers-reduced-motion: reduce` every animation and transition is cut to a single frame, and the money
map's coins don't render at all.

## Components (`web/src/components/ui.jsx`)

| Component | Notes |
|---|---|
| `Button`, `buttonClass` | `primary`, `secondary`, `danger`, `ghost`, `quiet`. Sizes `sm` 36px, `md` 44px, `lg` 52px. An async `onClick` shows a spinner and ignores further presses until it finishes (no double-submit). |
| `IconButton` | Requires a `label`, which becomes `aria-label` and a tooltip. |
| `Section`, `Card`, `List`, `Row` | Titled, bordered groupings. `Section` takes `count` and `action`. |
| `PageHeader` | Title, one-line explanation, primary action. |
| `Money` | Integer cents → `$1,234.50`, tabular, optionally signed and toned. |
| `Status` | Dot plus label, with tones neutral, info, gain, loss, warn and caramel. |
| `Avatar`, `Glyph` | Initials on a fixed six-color palette (all pass contrast with white); an icon in a square. |
| `Field`, `TextInput`, `AmountInput`, `Segmented`, `Toggle` | Labelled, with hint and error wired to `aria-describedby`. `AmountInput large` for the main amount of a flow. |
| `Modal` | A native `<dialog>` opened with `showModal()`, so the page behind it is inert. Labelled by its title; Escape closes it. It is a bottom sheet on phones and centered on wider screens. |
| `EmptyState` | Bo, a title, one sentence, and optionally the action that fills the space. |
| `Skeleton`, `SkeletonRows` | Loading placeholders shaped like the content, used instead of spinners in pages. |
| `Notice`, `ErrorText` | Inline messages; errors use `role="alert"`. |
| `Mascot` | Bo, by pose: `waving`, `peeking`, `chores`, `card`, `saving`, `shrug`, `thinking`, `sleeping`, `cheer`, `celebrating`, `tossing`, `worried`. |
| `ItemArt`, `LineArt` | A store item's picture: photo, else sticker, else emoji, else a bag. `LineArt` is the row-sized version for receipts and carts. |

## Bo usage rules

- Use the existing art in `web/public/bo/*.webp`. Don't redraw, recolor or crop him through his face.
- At most one Bo per screen. Never inside a money row, a receipt or a chart.
- Pose matches the moment: `waving` for welcome, `chores` for empty chores, `sleeping` for no alerts, `shrug` for
  errors, `peeking` in the wordmark.
- Bo's art always has `alt=""` because he is decorative. The words next to him carry the meaning.

## Store stickers

- Store items are pictured with stickers drawn in Bo's style: thick dark-brown outline, soft shading, warm colors,
  transparent background. They are objects only. Bo never appears in a sticker, so his one-per-screen rule still holds.
- The list lives in `assets/stickers/catalog.json` (`id`, `label`, fallback `emoji`, `group`). An item stores the id in
  `icon` and the fallback emoji in `emoji`, so clients that don't know the id still show something.
- To add one: add a catalog entry and a subject line in `scripts/gen-stickers.mjs`, run
  `node scripts/gen-stickers.mjs --only <id>`, check `assets/stickers/contact-sheet.png`, then run
  `node scripts/sticker-assets.mjs` to rebuild the images and every client's sticker list. Don't edit the generated
  `stickers.js`, `Stickers.swift` or `Stickers.kt` by hand.
- Stickers sit on the `surface-2` tile at about 72% of its size, never cropped.

## Voice

- Plain, warm, specific. Say what happened and what happens next: "Approve it with your PIN and they're paid on the
  spot."
- Money words are honest: "simulated money", "kinomy money", "the family bank". Never "free money", and never words
  that suggest a real bank, card, broker or exchange.
- The PIN sheet always says what the PIN approves ("Pay Sam $10.00 for Wash the car").
- Empty states say why the space is empty and what fills it.
- Sentence case everywhere. Curly quotes and apostrophes.

## Accessibility checklist (built in)

- Skip link, landmarks (`header`, `nav` with labels, `main`), one `h1` per page.
- Visible focus ring on everything focusable (`focus-visible` outline in the accent color).
- Targets are at least 36px, and 44px for primary actions on phones.
- Dialogs, menus (family switcher: `menuitemradio`, Escape and outside click close it), tabs on the public site
  (arrow keys, Home and End).
- Illustrated product previews on the public site are `role="img"` with a description of what they show.
- `/app` is `noindex` (meta tag and `X-Robots-Tag`), and `robots.txt` disallows `/app` and `/api/`.

## Recommended native changes (not made here)

The iOS (`ios/`) and Android (`android/`) apps were intentionally left alone. To match the web:

1. Adopt the token table above as asset-catalog / Compose color sets, with Night as the default and Paper as an option.
2. Use tabular figures for every amount (`.monospacedDigit()` / `FontFeatureSettings("tnum")`) and always show a
   sign on activity rows.
3. Replace pill-shaped primary buttons with 12pt-radius rectangles; keep pills for chips only.
4. Show status as dot plus word on chores, and end Pay / Request flows on the receipt-style confirmation.
5. Use Bo poses for empty states with the same copy as the web.
