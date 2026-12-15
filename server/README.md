# Birdhouse server

Private backend for two people. No pricing, no ads, no analytics, no
session replay. Rust (axum 0.8) + Postgres, runs on Umar's US VPS behind
Caddy. Deploying it is `HANDOVER.md`'s job; this file is the map.

## Shape

- `src/main.rs` config, pool, migrations, serve. Nothing else.
- `src/lib.rs` router, `AuthUser` extractor (couple id comes from the
  session membership row only), session issuing, rate-limit plumbing,
  partner wake-up dispatch.
- `src/handlers.rs` auth, pairing, Spark, quizzes, streak, push token.
- `src/house.rs` love notes, plans, bucket list, memories, media,
  games state/turns. Every query filters by the session couple; an id
  from another couple is a 404, same as a missing id (audit H4).
- `src/media.rs` R2 presigning: SigV4 implemented directly, private
  bucket, one exact key per URL, content-length/type bound into the
  upload signature (audit M1).
- `src/push.rs` FCM wake-up sender: OAuth2 JWT-bearer grant (RS256 via
  ring), data-only messages, type + opaque id payload (audit M2).
- `src/ws.rs` WebSocket presence + canvas stroke/text relay + live-game
  relay.
- `src/security.rs` Argon2id, tokens, codes, lockout, rate limiter,
  sealed-answer rule, in-sync score, push payload shape.
- `src/streak.rs` freeze/repair state machine + per-partner timezone
  couple day.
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
Register accepts an optional IANA `timezone`.

Pairing: `POST /v1/pairing/create|join|regenerate`. 8-char code from a
31-char unambiguous alphabet, SHA-256 at rest, single-use, 24h expiry,
5 join attempts/15min/IP, generic error for every failure. Regenerate
makes the old code inert and disconnects both sides; house data is kept,
and joining with the new code reactivates both.

House core: `GET /v1/me`, `PUT /v1/me/timezone`,
`GET|POST /v1/spark/today`, `GET /v1/quizzes`,
`GET|POST /v1/quizzes/{id}`, `GET /v1/content/version`,
`GET /v1/streak`, `POST /v1/streak/repair`, `POST /v1/push/register`,
`GET /v1/ws`, `GET /health`. `/v1/me` and `/v1/streak` include `day`
(the couple day) and both partners' timezones.

Sealed answers: a partner's Spark/quiz answer is not serialised at all
until both are in. Quiz results include an in-sync percentage.

Streak: a day counts when both answered the Spark. A freeze is banked
every 7 days (max 2) and auto-used on a missed day. With no freeze, the
day after a miss is a repair window: both Sparks plus one shared action
(canvas, quiz, love note, or game turn that couple day), then
`POST /v1/streak/repair`.

Timezone: each partner sets an IANA timezone (`PUT /v1/me/timezone`,
null clears). The couple day is the earlier of the two local dates, so
it flips only after both partners' midnights and nobody's day is cut
short; both always see the same Spark. A partner without a timezone
falls back to `STREAK_UTC_OFFSET_MINUTES`.

Love notes: `POST|GET /v1/notes`, `POST /v1/notes/{id}/read` (partner
only, idempotent), `DELETE /v1/notes/{id}` (author only). Body max
2000 chars, list newest first.

Plans: `POST|GET /v1/plans` (`?status=planned|done|cancelled`),
`GET|PUT|DELETE /v1/plans/{id}`. PUT replaces editable fields (null
clears notes/location/ends_at); `status` omitted keeps current. Either
partner may edit.

Bucket list: `POST|GET /v1/bucket`, `PUT|DELETE /v1/bucket/{id}`.
Same replace rules; `done` omitted keeps state, `done:true` stamps
done_at/done_by once, `done:false` clears. Open items list first.

Media: `POST /v1/media/presign-upload` `{content_type, content_length}`
returns a presigned PUT URL (exact key `couples/{couple_id}/{uuid}`,
exact length/type in the signature, 5-15 min expiry) plus headers the
client must send. Images (jpeg/png/webp/heic/heif) max 25MiB, mp4/mov
max 100MiB, 30 presigns/hour/user. After uploading, the client calls
`POST /v1/media/{id}/complete`; the server HEADs the object and marks
it `ready` only if size and type match, else `rejected` and the object
is deleted. `GET /v1/media/{id}` returns metadata plus a short-lived
presigned `download_url` when ready. `DELETE /v1/media/{id}` removes
row and object. Unconfigured R2: presign/complete answer
`503 media_disabled`; reads still work with `download_url: null`.

Memories: `POST|GET /v1/memories`, `GET|PUT|DELETE /v1/memories/{id}`.
`media_ids` must be ready media of this couple (max 20); on PUT,
omitted keeps current photos, a list replaces them. Deleting a memory
does not delete media objects.

Games: `POST|GET /v1/games` (`?status=`, `?kind=`),
`GET /v1/games/summary`, `GET /v1/games/{id}`,
`GET /v1/games/{id}/turns?after_seq=&limit=`,
`POST /v1/games/{id}/accept|decline|cancel|turn|resign|finish`.
The server stores state and enforces turns; rules are the client's.
Create makes an invite (`first_turn: "me"|"partner"`), partner accepts
to activate. A turn is `{move, state, expected_version, next_turn?}`:
only the player whose turn it is, version must match (optimistic
concurrency), `next_turn` is `partner` (default), `me`, or `none`
(either may move next, for co-op). State max 32KB, move max 8KB.
Finish takes `winner: "me"|"partner"|"draw"`. Summary is the running
score per kind from the caller's point of view. Kinds: pairfall, 2048,
block_bloom, charades, tower_together, four_in_a_row, sling_puck,
crushwords, find_the_match, chess, dots_and_boxes, number_connect,
hangman, table_tennis, darts_301, word_connect.

Push: `POST /v1/push/register` stores the device token. Wake-ups are
FCM data-only messages whose entire payload is
`{"type": "...", "id": "<opaque>"}`: never content, names, or location
(audit M2); the app fetches from this server and composes display text
locally. Types: `pairing`, `spark` (id = couple day), `quiz` (id =
pack id), `note`, `plan`, `bucket`, `memory`, `game_invite`,
`game_accepted`, `game_turn`, `game_finished` (id = object UUID).
Edits and deletes do not notify. A token FCM reports UNREGISTERED is
deleted. Unconfigured FCM: sends are no-ops, nothing else changes.

WebSocket: `Authorization: Bearer ...` on upgrade, room from the session.
Client sends `{"type":"stroke"|"text"|"clear","payload":{...}}`,
`{"type":"game","payload":{...}}` (live-game relay, not persisted), or
`{"type":"ping"}`. Server sends `presence`, `canvas_snapshot` (last 200
events), and relays partner events with `from`. 16KB max message,
900 msgs/min, 120s idle timeout.

## Configuration

Environment only; see `.env.example` for names and `HANDOVER.md` for
deploy. Optional integrations degrade gracefully: no
`FCM_SERVICE_ACCOUNT_FILE` means no push, missing `R2_MEDIA_*` means
media endpoints answer 503. Startup logs say which are enabled.

## Run locally

Needs Postgres. `DATABASE_URL=postgres://... cargo run` applies
migrations on boot and binds `BIND_ADDR` (default `127.0.0.1:8080`).
No test suite, by the owner's decision (see HANDOVER.md): verify by
running the real service against a real Postgres and walking the
HANDOVER.md checklist.

## Not built yet (deliberate)

- Location: latest-point-only, overwritten, deleted when switched off
  (audit M4), when the feature lands.
- Saved drawings gallery, date-idea swiping: client/content slices,
  no server shape agreed yet.
- Game rules: client-side by design; the server enforces turn order,
  state size, and versioning only.
