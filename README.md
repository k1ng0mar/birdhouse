# Birdhouse

A private app for two people in a long distance relationship. One shared
house: the days you have together, a Daily Spark each morning, love notes,
a drawing canvas you both draw on at once, forty two quiz packs, twenty
boards for two players, shared plans and memories, and ten widgets that sit
on your home screen.

Built for one couple, at the standard of something you would ship. No ads,
no analytics, no trackers, no session replay. There is no email address and
no phone number: a username, a password and a one time invite code are the
whole identity.

Personal project, open sourced for reference. Not a product and not
accepting contributions.

## Quickstart

Prerequisites: Flutter 3.50.2, Rust 1.85 or newer, Postgres 17. The server
directory ships a Compose file that starts the database and the API
together, so Postgres does not need installing by hand.

```bash
cd server && docker compose up -d     # API on 127.0.0.1:8082
cd .. && flutter pub get
flutter run --dart-define=BIRDHOUSE_SERVER=https://your-host
```

The address has to be HTTPS: the app disables cleartext by design, so plain
`http://` is refused on every build. For local work put Caddy in front of
the Compose stack along the lines of `server/deploy/Caddyfile.example`, or
point the define at a server you already run.

Without the define the app runs against no server at all. Every screen
shows its empty state and the account step says no server configured. It is
only useful once you point it at one.

## What is in it

Five tabs, one navigation bar. Home carries today: days together, streak,
the Daily Spark and whatever your partner has sent. Draw is a shared canvas
and the love notes. Games holds the quiz packs and the twenty boards. Plans
holds the calendar, the bucket list, memories and promises. Profile holds
the account.

Everything syncs the moment you pair. Pair once and both accounts see the
same house, the same streak and the same boards, so neither of you has to
set anything up twice.

The twenty boards split into three kinds. Sixteen take turns through
`/v1/games`, so a move on one phone appears on the other. Three of them
(Charades, Sling Puck and Table Tennis) run continuously instead, and relay
over the socket rather than waiting for a turn. Maze Chase is refereed by
the server itself: it simulates at twenty ticks a second and broadcasts
snapshots, which is why it is the only board that turns the phone to
landscape.

Date ideas are a swipe deck. An idea you both like goes on the bucket list
by itself, and a match can be planned from the same card. A house can ask
for a few new ones, or one for the week based on what it liked, to be
written by the AI endpoint its server is configured with. The same
endpoint writes new quiz packs and charades prompts. With no endpoint the
deck, packs and prompts stay as they are. Distance is text, kilometres apart and last seen,
because there is no map SDK and no third party tile request.

## Privacy

The server is one Rust service and one Postgres database that you host
yourself. Nothing leaves the two phones except what the partner sees,
and the one exception the server owner chooses: when the AI endpoint is
configured, a request for new date ideas sends it the fixed instructions
and the idea text the house has already seen. It never sends names, notes,
answers or locations. With AI_BASE_URL unset that request leaves nowhere.

Firebase Cloud Messaging is the only third party service, and it is used
for wake ups only. A push carries a type and an opaque id; the notification
text is composed on the phone. Permissions are asked in context: location
is off until you turn it on, and only the latest position is kept.

Unlink ends the house for both of you and deletes everything shared in it.
Delete account is refused while you still have a house, so one partner can
never erase the other's.

## First run

Sign in or create an account, write down the recovery code it shows once,
then pair. Share your invite code or enter your partner's. Invite codes are
single use and last 24 hours. A code cannot be shown a second time, so
`New code` on the pair up step issues a fresh one; the old one stops working
and nothing in the house is lost.

A stored session is restored on launch, so each phone signs in once. If the
server cannot be reached while a session is on the phone, the app says so
rather than falling back to sample data.

The phone's IANA timezone goes up at sign in and on resume, so the couple
day flips after both partners' midnights.

Forgot the password? From the sign in screen, `Forgot your password?`. The
recovery code sets a new password and issues a fresh code.

In Profile you will find the anniversary, Widget Studio, hide note text,
push notifications, location sharing, a new recovery code, password change,
sign out (this phone, or everywhere, which revokes every session of the
account on the server), unlink and delete account.

## Love Coins

A small economy earned by showing up together. Nothing is bought with real
money.

The server owns it. `coin_ledger` is the truth and balances are sums of it,
every reward carries an idempotency key per recipient, and daily caps count
rows on the couple's timezone day. Values and prices live in `eco_config`
and `shop_items`, so rebalancing is a SQL change rather than a release.

Coins come from the Daily Spark when both have answered, notes, drawings,
finished plans, memories, streak milestones and the weekly goal. Caps stop
farming. Coins move into the house jar to spend on Pip's wardrobe and
habitats.

Three levels run alongside: your affection level, your partner's, and Pip's
house level from combined XP. They are cosmetic and permanent. No perks, no
decay, no buying XP. Level 2 costs 100 XP, level 3 costs 225.

Promises are experiences rather than parcels: purchased, accepted,
scheduled, which creates a plan, then completed when the recipient redeems
it. Declined, cancelled and expired promises refund idempotably, and
cancelling the linked plan returns the promise to accepted.

## Build the server

The backend is Rust with axum, sqlx and Postgres. It runs in Docker
Compose behind Caddy: `cd server && docker compose up -d`.

`server/.env.example` lists the variables; copy it to `.env` (mode 0600,
never committed) and fill it in. Migrations run on boot.

`server/README.md` documents the HTTP surface, endpoint by endpoint.

## Build the release APK

Release builds refuse to run without a real keystore.
`android/app/build.gradle.kts` throws rather than sign with the debug key,
so `android/key.properties` (gitignored, example alongside it) has to exist
first.

```bash
# once, kept outside the repo: losing it means losing the ability to update
keytool -genkey -v -keystore ~/birdhouse-release.jks -keyalg RSA \
  -keysize 2048 -validity 10000 -alias birdhouse

cp android/key.properties.example android/key.properties
# fill in storePassword, keyPassword, keyAlias, storeFile (absolute path)

flutter build apk --release --dart-define=BIRDHOUSE_SERVER=https://api.your-host
# build/app/outputs/flutter-apk/app-release.apk
```

Push needs Firebase, and the Android build stops without its config file.
Create a Firebase project with the application id
`com.thatonebird.birdhouse`, drop `google-services.json` into `android/app/`
(gitignored), and point the server at a service account JSON with the Cloud
Messaging API enabled. Without the server credentials the Notifications
toggle reports that push is unavailable rather than failing.

Install the APK on both phones (`adb install -r app-release.apk`, or copy
the file across) and pair once.

## How the repo is laid out

| Path | What it is |
|---|---|
| `lib/` | The Flutter app, one file per screen or service |
| `lib/games/` | The Games tab: catalogue, shared board chrome, two phone sync, one file per board |
| `server/` | The Rust backend, axum plus Postgres, self hosted |
| `server/migrations/` | Schema and seed content, applied on boot |
| `android/.../widgets/` | The ten Glance home screen widgets |
| `LICENSE` | MIT, with a note on the bundled fonts |
| `SECURITY.md` | Threat model and how to report something |
| `CHANGELOG.md` | What ships, by version |

Fonts are Cabinet Grotesk for display and Switzer for UI, both under the
Fontshare free licence; the licence files ship in `assets/licenses/`.

Android only. There are no `ios/`, `macos/`, `windows/`, `linux/` or `web/`
directories; the app guards on `TargetPlatform.android` and nothing else is
built or tested.

## Tests and CI

There is no broad test suite, and none is planned: tests written by the
person who wrote the code confirm bias rather than prove anything, so the
real check is running the app against the real service.

What does exist is small, specific, and runs on every push:

- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, and
  `cargo build --release --locked`
- `flutter analyze` and `flutter test` on Flutter 3.50.2
- ten focused Flutter tests in `test/`, added alongside specific features
  (the two-phone game links, the seasonal gates, shikaku, and a few UI
  regressions). They pin behaviour rather than prove correctness.
- the Love Coins economy integration test, which creates its own throwaway
  database and runs the real migrations:

```bash
cd server
TEST_DATABASE_URL=postgres://user:pass@127.0.0.1:5432/postgres cargo test --test economy
```
