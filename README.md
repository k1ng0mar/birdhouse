# Birdhouse

A private app for two people in a long-distance relationship. One shared
house: days together, a Daily Spark, love notes, a live drawing canvas,
quiz packs, twenty two-player boards, shared plans, memories and
home-screen widgets. Built for one couple, to the craft bar of a shipped
product.

Everything the two of you write stays between the two of you. No ads, no
analytics, no trackers, no session replay. No email or phone number: a
username, a password and the pairing are the whole identity.

## What is in the tree

| Path | What it is |
|---|---|
| `lib/` | The Flutter app (Android first; iOS builds but is untested): one file per screen or service |
| `lib/games/` | The Games tab: catalogue (`games_page.dart`), shared board chrome (`game_shell.dart`), two-phone sync (`game_link.dart`) and one file per board |
| `server/` | The Rust backend: axum + Postgres, self-hosted |
| `docs/product-spec.md` | The feature spec and the pinned design language (§17) |
| `DESIGN.md` | The design tokens as built |
| `docs/security-audit-2026-12-15.md` | The audit the code is written against |
| `server/HANDOVER.md` | How to deploy, verify, back up and roll back the server |
| `android/app/src/main/kotlin/.../widgets/` | The ten Glance home-screen widgets |

## Dependencies

New since the first build: `flutter_timezone` (the couple's timezone),
`image_picker` + `path_provider` (memory photos, widget images),
`geolocator` (location sharing), `share_plus` (invite and recovery code
sharing), `firebase_core`, `firebase_messaging` and
`flutter_local_notifications` (push). Run `flutter pub get` on a machine
with Flutter before anything else; `pubspec.lock` is rewritten by it.

## Push notifications (Firebase)

Push needs a Firebase project, and the Android build fails without its
config file:

1. Create a Firebase project and add an Android app with the application
   id `com.thatonebird.birdhouse`.
2. Download `google-services.json` into `android/app/` (gitignored).
3. On the server, set `FCM_SERVICE_ACCOUNT_FILE` (and optionally
   `FCM_PROJECT_ID`) to a service account JSON with the Cloud Messaging
   API enabled; see `server/.env.example`.

Without the file the build stops; without the server credentials the
Notifications toggle reports that push is not available. Wake-ups carry a
type and an opaque id only (audit M2); the notification text is composed
on the phone.

## Run it against your server

The app takes the backend address at build time. Without it the app shows
empty states and a "no server configured" screen, so it is only useful once
you point it at a server.

```bash
flutter pub get
flutter run --dart-define=BIRDHOUSE_SERVER=https://api.your-host
```

Sign in or create an account, note the recovery code shown once, then pair:
share your invite code or enter your partner's. Invite codes are single use
and last 24 hours, and a code cannot be shown again after you leave the
screen, so `New code` on the pair-up step issues a fresh one (the old one
stops working, and nothing in the house is lost).

Behaviour worth knowing:

- A stored session is restored on launch, so each phone signs in once. If
  the server cannot be reached while a session is on the phone, the app says
  so instead of dropping into demo data.
- The phone's IANA timezone is sent at sign-in and on resume, so the couple
  day (Spark, streak, days together) flips after both partners' midnights.
- Forgot the password? Sign in screen, then "Forgot your password?" — the
  recovery code sets a new password and issues a fresh code.
- In Profile: anniversary (day one), Widget Studio, hide note text, push
  notifications, location sharing (off by default), a new recovery code,
  password change, sign out (this phone, or everywhere: every session of the
  account is revoked on the server), unlink and delete account.
- **Unlink** ends the house for both and deletes everything shared in it
  (notes, plans, drawings, photos, memories, bucket list, games, canvas,
  streak). Both accounts stay and either can pair again.
- **Delete account** is refused while you still have a house: unlink first,
  so a delete can never erase a partner's house.
- Signing out clears the session, drops the push token and blanks the
  widget data on that phone.

## Love Coins

A small economy earned by showing up together; nothing is bought with real
money. The server owns it: `coin_ledger` is the truth (balances are sums),
every reward has an idempotency key per recipient, daily caps count rows on
the couple's timezone day, and values/prices live in `eco_config` and
`shop_items` so rebalancing needs SQL, not a release.

- **Coins**: personal wallets plus a house jar. Earn from the Daily Spark
  (both answered), notes, drawings, finished plans, memories, streak
  milestones and the weekly goal; caps stop farming. Move coins into the jar
  to spend on Pip's shared wardrobe and habitats.
- **Three levels**: your affection level, your partner's, and Pip's house
  level (combined XP). Cosmetic and permanent: no perks, no decay, no buying
  XP. XP curve: level 1 at 0, level n costs 100 + 25(n−1), so level 2 is 100
  total and level 3 is 225.
- **Shop**: Pip's wardrobe and habitats (house-owned), four paid Widget
  Studio looks (personally owned, giftable), promises (movie night, dinner
  date, an hour of attention, voice/video notes, pick the next game, future
  date voucher) and custom rewards one partner writes for the other.
- **Promises** are experiences, not parcels: purchased → accepted →
  scheduled (creates a plan in Plans) → completed when the recipient
  redeems it. Declined, cancelled or expired (14 days) refunds are
  idempotent; cancelling or deleting the linked plan returns the promise to
  accepted.

## Build the release APK

Release builds refuse to run without a real keystore:
`android/app/build.gradle.kts` throws rather than sign with the debug key
(`android/key.properties` is gitignored; the example is
`android/key.properties.example`). The release manifest declares INTERNET,
location and notification permissions itself — the debug and profile
manifests only carry INTERNET for the Flutter tool.

```bash
# once, kept outside the repo: losing it means losing the ability to update
keytool -genkey -v -keystore ~/birdhouse-release.jks -keyalg RSA \
  -keysize 2048 -validity 10000 -alias birdhouse

cp android/key.properties.example android/key.properties
# fill in storePassword, keyPassword, keyAlias, storeFile (absolute path)

# and android/app/google-services.json from your Firebase project

flutter build apk --release --dart-define=BIRDHOUSE_SERVER=https://api.your-host
# android/app/build/outputs/flutter-apk/app-release.apk
```

Install it on both phones (`adb install -r app-release.apk`, or copy the file
across) and pair once.

A debug APK builds (widget Kotlin included) with any `google-services.json`
in place; the release build additionally needs the keystore above.

## What is local on purpose

- Four in a Row, Battleship and Guess Who play across two phones through
  `/v1/games`; Battleship and Guess Who keep fleets and character picks
  private until the match ends. Maze Chase runs live on both phones at
  once: the server simulates at 20 ticks a second and broadcasts snapshots
  over the socket, so it is the only board that turns the phone to
  landscape. Thirteen more boards take the same turn model (Pairfall, 2048,
  Block Bloom, Tower Together, Word Connect, Shikaku, Crushwords, Find the
  Match, Chess, Number Connect, Hangman, Darts 301, Dots and Boxes).
  Charades, Sling Puck and Table Tennis stay pass-and-play on one phone:
  each is continuous rather than turn-based, so they need a stroke relay or
  a server live engine instead.
  Arcade rewards pay on finish or resign; Maze Chase pays none (build spec,
  game 20).
- Live Distance is text (kilometres apart and last seen), not a map: no map
  SDK and no third-party tile requests.
- Date ideas are a hand-written long-distance list; nothing is swiped.
- Widget Studio sets a card colour (including the four paid looks once
  owned) and an optional photo background per widget and adds it to the
  home screen. Glance cannot load custom fonts.

## Deploy the server

`server/HANDOVER.md` is the whole procedure: box hardening, secrets, Docker
Compose or systemd, Caddy, the functional checklist, backup and restore,
rollback. Read it before touching the box, and deploy the server before
installing an APK that talks to it: migration 0005 adds the anniversary,
last-seen, location and drawings endpoints; migration 0007 adds sealed setup
storage and character data for Battleship and Guess Who. The app also needs a
server that sends `together_since` and `days_together` from `/v1/me`.

## No tests, on purpose (one exception)

The owner's ruling: tests written by the person who wrote the code confirm
bias rather than prove anything. Verify by running the real app and the real
service instead. Do not add a test suite or a CI test step.

The exception the owner asked for is the Love Coins economy backend:
`server/tests/economy.rs` covers duplicate rewards, caps, concurrent
purchases, insufficient funds, promise refunds and dual-partner rewards
against a real Postgres:

```bash
cd server
TEST_DATABASE_URL=postgres://user:pass@127.0.0.1:5432/postgres cargo test --test economy
```
