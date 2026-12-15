# Birdhouse server

Private backend for two people. No pricing, no ads, no analytics, no
session replay. Rust (axum 0.8) + Postgres, runs on Umar's US VPS behind
Caddy. Deploying it is `HANDOVER.md`'s job; this file is the map.

## Shape

- `src/main.rs` config, pool, migrations, serve. Nothing else.
- `src/lib.rs` router, `AuthUser` extractor (couple id comes from the
  session membership row only), session issuing, rate-limit plumbing.
- `src/handlers.rs` every HTTP endpoint.
- `src/ws.rs` WebSocket presence + canvas stroke/text relay.
- `src/security.rs` Argon2id, tokens, codes, lockout, rate limiter,
  sealed-answer rule, in-sync score, push payload shape.
- `src/streak.rs` freeze/repair state machine.
- `migrations/` schema + seed content. Content is data: new quiz packs
  and Sparks are new migration files with INSERTs, no app release.
- `deploy/` Caddyfile example, systemd unit (Docker alternative),
  encrypted backup script.

## API (all JSON, errors are `{"error":"code"}`)

Auth: `POST /v1/auth/register|login|refresh|recover`,
`POST /v1/auth/logout|logout-all|recovery/regenerate`.
Username + password (10+ chars), Argon2id, per-IP rate limits, per-account
lockout (5 fails, then 1m doubling to 60m). Access token 15 min, refresh
30 days, rotating with reuse detection (replay kills the family). Login
revokes other sessions. Recovery code shown once at register, hashed at
rest, single-use, regenerable in Profile (old code dies immediately).

Pairing: `POST /v1/pairing/create|join|regenerate`. 8-char code from a
31-char unambiguous alphabet, SHA-256 at rest, single-use, 24h expiry,
5 join attempts/15min/IP, generic error for every failure. Regenerate
makes the old code inert and disconnects both sides; house data is kept,
and joining with the new code reactivates both.

House: `GET /v1/me`, `GET|POST /v1/spark/today`, `GET /v1/quizzes`,
`GET|POST /v1/quizzes/{id}`, `GET /v1/content/version`,
`GET /v1/streak`, `POST /v1/streak/repair`, `POST /v1/push/register`,
`GET /v1/ws`, `GET /health`.

Sealed answers: a partner's Spark/quiz answer is not serialised at all
until both are in. Quiz results include an in-sync percentage.

Streak: a day counts when both answered the Spark. A freeze is banked
every 7 days (max 2) and auto-used on a missed day. With no freeze, the
day after a miss is a repair window: both Sparks plus one shared action
(canvas event or quiz answer that day), then `POST /v1/streak/repair`.

WebSocket: `Authorization: Bearer ...` on upgrade, room from the session.
Client sends `{"type":"stroke"|"text"|"clear","payload":{...}}` or
`{"type":"ping"}`. Server sends `presence`, `canvas_snapshot` (last 200
events), and relays partner events with `from`. 16KB max message,
900 msgs/min, 120s idle timeout.

## Run locally

Needs Postgres. `DATABASE_URL=postgres://... cargo run` applies
migrations on boot and binds `BIND_ADDR` (default `127.0.0.1:8080`).
No test suite, by the owner's decision (see HANDOVER.md): verify by
running the real service against a real Postgres and walking the
HANDOVER.md checklist.

## Not built yet (deliberate)

- R2 media presigning: no media endpoints yet. When built: private
  bucket, no public/dev URL, presigned PUT to one random-UUID key,
  5-15 min expiry, content-length cap, validate type/size after upload,
  bucket-scoped token separate from the backup token (audit M1).
- FCM sending: push tokens are stored; nothing is sent yet. When wired,
  payloads are `{"type": "...", "id": "<opaque>"}` only, never content,
  names, or location (audit M2). Service-account key 0600 like a DB
  password.
- Games, notes, plans, memories, location: later slices. Location, if
  added, is latest-point-only, overwritten, deleted when switched off
  (audit M4).
