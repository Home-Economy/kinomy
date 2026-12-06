# kinomy for iPhone

SwiftUI, iOS 17+. Written on Linux and **not yet compiled**. The first build
on a Mac will likely surface some type errors. These were checked without
Xcode:

- every file passes `swiftc -parse`
- `Models.swift` and the Postgres date parser decode real responses from the API

## Build on a Mac

```sh
brew install xcodegen
cd ios
xcodegen                 # makes Kinomy.xcodeproj from project.yml
open Kinomy.xcodeproj
```

1. Set your Team in Signing & Capabilities, or put it in `DEVELOPMENT_TEAM` in `project.yml`.
2. Run the API on the same Mac: `npm run db:up && npm run db:migrate`, then `cd server && npm run dev`.
   The Simulator reaches it at `http://localhost:8787` (`Kinomy/Config/Debug.xcconfig`).
3. Run on an iPhone 15 or newer Simulator.

A real phone can't reach `localhost`. Change `KINOMY_API_URL` in `Debug.xcconfig` to your Mac's LAN address
(`http:/$()/192.168.x.x:8787`).

## Clerk dashboard setup

The sign-in screens read the instance settings at runtime, so these are dashboard switches, not code:

- **User & authentication → Username**: on. The server gives parent-added kids a random username, and kids who sign up
  themselves can use username + password.
- **Email**: on, but **not required**. Parents use it. Kids' logins have no email, and the server can't create them
  while email is required.
- **Domains**: add the DNS records Clerk lists (the `clerk.` CNAME and the others). Until
  `clerk.kinomy.jiayangchen.com` resolves, no one can sign in from the app.
- **Password**: on.
- **Apple**: on, with the native app's bundle ID `com.jiayangchen.kinomy` and your Team ID.
  Sign in with Apple uses the native sheet.
- **Google**: on.
- **Native applications**: register the iOS app (Team ID + bundle ID). This makes the
  `webcredentials:clerk.kinomy.jiayangchen.com` associated domain work.
- **Webhooks**: add `https://<api>/webhooks/clerk` for `user.created`, `user.updated` and `user.deleted`,
  then put its signing secret in `server/.env` as `CLERK_WEBHOOK_SIGNING_SECRET`.

## Layout

| Folder | What |
|---|---|
| `App/` | Entry point, root routing, push registration, Info.plist, entitlements |
| `Config/` | xcconfigs (Clerk publishable key, API URL) and `AppConfig` |
| `Theme/` | Cobalt tokens, fonts, pill buttons, cards, form helpers, money formatting, haptics |
| `Mascot/` | `Mascot(pose:)`. Art is in the asset catalog as `bo-<pose>`, built from `assets/bo` by `node scripts/bo-assets.mjs` |
| `Networking/` | API client (Clerk token as Bearer), models, realtime WebSocket |
| `Security/` | PIN keypad, Face ID keychain vault, the coordinator that asks for a PIN and retries on a wrong one, the NFC card reader |
| `State/` | `AppModel`: families, selected family, home data |
| `Features/Auth` | Custom Clerk sign-in/sign-up, one view per step |
| `Features/Onboarding` | Create family, join by QR, set PIN |
| `Features/Parent` | Kids (add kid + sign-in QR, allowance, limits, removal), invites, family settings |
| `Features/Home`, `Pay`, `Chores`, `Me`, `Parent`, `Notifications` | The tabs and their screens |
| `Features/Store` | Kid shop and pay code; parent store (hand over, items, sales, cards) and the register |

## Store and NFC cards

- The register reads NFC cards with Core NFC (`Security/NFCReader.swift`). The app needs the **NFC Tag Reading**
  capability: `Kinomy.entitlements` has `com.apple.developer.nfc.readersession.formats = [TAG]`, and `Info.plist`
  has `NFCReaderUsageDescription` plus one ISO 7816 select identifier (required by iOS when polling ISO 14443).
  Turn on NFC Tag Reading for the App ID in the Apple Developer portal too.
- NFC needs a physical iPhone (XR or newer); the simulator can't read tags. Cheap NTAG213/215 stickers work. The app
  only reads the tag's ID; the server hashes it and caps every tap.
- Tablets: the iOS app is iPhone-only. On an iPad, parents use the web register (QR codes and requests).

## How kids sign in

**New kid:**
1. A parent taps Me → Kids → +, and their phone shows a QR.
2. On the kid's phone, "I'm a kid: scan" reads it.
3. The kid picks their name and `$handle`, then a PIN.

There's no email and no password.

**Signed out or a new phone:** the parent opens the kid's page and taps Sign-in code. Codes work
once and last 10 minutes.

**Second family:** a kid who already has kinomy uses Join with a code.

## Rules this app follows

- No money logic here. Every money action is one API call. The server checks the PIN,
  balances, limits and freezes; the app only shows the result.
- Every money request carries an idempotency key. A retry of the same intent reuses its key;
  changing the amount, recipient or note makes a new key.
- Amounts are integer cents end to end. The keypad parses text into cents without floating point.
- Face ID stores the PIN in the Keychain (`.biometryCurrentSet`, this device only). The server
  still verifies it. A saved PIN that the server rejects is deleted.
- Bo never appears on money-critical screens: the amount keypad, recipient, PIN or receipt.
