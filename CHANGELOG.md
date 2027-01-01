# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2027-01-01

### App

- Pairfall is simultaneous on two phones: both pieces fall at once, locks
  commit without turns, and concurrent locks rebase instead of clobbering.
- Create tab: Notes and Saved drawings segmented, canvas pushed, and one
  Leave Something sheet from Home and Create.
- Pairing invites work as QR codes and `birdhouse://pair/` links as well
  as typed codes; scanning fills the code, never auto-joins.
- Presence and status loop: canonical status pills, labels that clear on
  the partner's live writes, loading skeletons instead of blank cards.
- Join sheet with distinct invite failure states; MatchSheet on
  server-confirmed matches; the date-idea deck goes read-only offline.
- Offline honesty end to end: real connectivity signal, driven offline
  banner, Not sent draft labels.
- Rendered-UI audit fixes: nav bar overflow, label wrapping at large font
  scales, MatchSheet title cap, QR layout crash in debug.

### Server

- Pause persists in shared game state across reconnects; game invites
  expire 7 days after creation.
- Structured auth-event audit log: register, login, refresh theft
  detection, pairing, account deletion.

## [1.0.0] - 2026-12-21

First release. Everything below ships; nothing here is planned.

### App

- Pairing by single-use invite code joins two accounts into one house. Both
  phones get the same days, streak, notes, drawings and boards.
- Daily Spark with sealed answers, 42 quiz packs, and 20 two-player boards:
  16 take turns through `/v1/games`, Charades, Sling Puck and Table Tennis
  relay live over the socket, and Maze Chase is refereed by the server.
- Shared canvas, love notes, plans, memories, bucket list, date ideas.
- Seasonal content gated by date: advent calendar and holiday packs.
- Coins economy: a ledger with idempotency keys, purchase, spend, and
  balance.
- Ten home-screen widgets on Android via Glance.
- Location sharing that keeps only the latest point, and only while the
  toggle is on.
- Push wake-ups carry a type and an opaque id; the notification text is
  composed on the phone.

### Server

- Rust (axum 0.8) with Postgres. Ten migrations.
- Argon2id passwords, recovery codes, 256-bit opaque tokens stored as
  SHA-256, 15-minute access and 30-day rotating refresh with reuse
  detection.
- Hashed single-use pairing codes with generic errors and attempt caps.
- Per-IP rate limits, a 64 KB body cap, and a 16 KB WebSocket frame cap.
- Couple scoping on every query: a missing id and another couple's id both
  return 404.
- Sealed game state (Battleship fleets, Guess Who picks) held server-side
  and never returned to the opponent.
- Media uploads presigned to Cloudflare R2, with a HEAD check before a
  file is marked ready.
- Docker Compose deploy; the database is reachable only on the compose
  network.

### Security

- Release builds refuse to sign with the debug key.
- `allowBackup=false`, cleartext traffic off, network security config, and
  minimal permissions.
- Migration `0010` restores the one-active-house-per-user invariant at the
  database layer.
