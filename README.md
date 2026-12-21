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

Date ideas are a hand written long distance list, not a swipe deck. Live
Distance is text, kilometres apart and last seen, because there is no map
SDK and no third party tile request.

## Privacy

The server is one Rust service and one Postgres database that you host
yourself. Nothing leaves the two phones except what the partner sees.

Firebase Cloud Messaging is the only third party service, and it is used
for wake ups only. A push carries a type and an opaque id; the notification
text is composed on the phone. Permissions are asked in context: location
is off until you turn it on, and only the latest position is kept.

Unlink ends the house for both of you and deletes everything shared in it.
Delete account is refused while you still have a house, so one partner can
never erase the other's.

## Run it

The app takes its backend address at build time.

```bash
flutter pub get
flutter run --dart-define=BIRDHOUSE_SERVER=https://api.your-host
```

Without that define the app shows empty states and a "no server configured"
screen. It is only useful once you point it at a server.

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
Compose behind Caddy.

```bash
cd server
docker compose up -d
```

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
| `docs/product-spec.md` | The feature spec and the pinned design language |
| `DESIGN.md` | The design tokens as built |
| `docs/security-audit-2026-12-15.md` | The audit the code is written against |

Fonts are Cabinet Grotesk for display and Switzer for UI, both under the
Fontshare free licence; the licence files ship in `assets/licenses/`.

## Tests

There is no CI test step. The owner's position: tests written by the person
who wrote the code confirm bias rather than prove anything, so he verifies
against the real app and the real service. What exists in the tree:

- ten focused Flutter tests in `test/`, added alongside specific features
  (the two-phone game links, the seasonal gates, shikaku, and a few UI
  regressions). They pin behaviour; they are not a suite and not a gate.
- the Love Coins economy integration test, which runs against a real
  Postgres:

```bash
cd server
TEST_DATABASE_URL=postgres://user:pass@127.0.0.1:5432/postgres cargo test --test economy
```
