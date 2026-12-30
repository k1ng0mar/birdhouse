# Birdhouse server

Private backend for two people. No pricing, no ads, no analytics, no
session replay. Rust (axum 0.8) + Postgres, runs on one VPS behind Caddy.
Deploying it is `docker compose`'s job; this file is the map.

## Shape

- `src/main.rs` config, pool, migrations, serve. Nothing else.
- `src/lib.rs` router, `AuthUser` extractor (couple id comes from the
  session membership row only), session issuing, rate-limit plumbing,
  partner wake-up dispatch.
- `src/handlers.rs` auth, pairing, Spark, quizzes, streak, push token.
- `src/house.rs` love notes, plans, bucket list, memories, media,
  and the shared game API. Every query filters by the session couple; an id
  from another couple is a 404, same as a missing id (audit H4).
- `src/sealed_games.rs` server-owned Battleship and Guess Who rules. Unrevealed
  fleets and character picks live in `game_secrets`, never in public state or
  turn logs.
- `src/ideas.rs` the date-idea deck, votes, automatic bucket matches,
  AI-written batches and the weekly pick; `src/ai.rs` the optional
  OpenAI-compatible client. `src/content.rs` writes quiz packs and
  charades prompts.
- `src/advent.rs` the shared December doors.
- `src/media.rs` R2 presigning: SigV4 implemented directly, private
  bucket, one exact key per URL, content-length/type bound into the
  upload signature (audit M1).
- `src/push.rs` FCM wake-up sender: OAuth2 JWT-bearer grant (RS256 via
  ring), data-only messages, type + opaque id payload (audit M2).
- `src/ws.rs` WebSocket presence + canvas stroke/text relay + live-game
  relay. `src/live.rs` adds the changed events for every write: after any
  successful non-GET, the partner's open sockets get
  `{type: "changed", topic, id}` for the one thing that moved.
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
`POST /v1/auth/logout|logout-all|recovery/regenerate`, `POST /v1/auth/password`
(verifies the current password, revokes the other sessions).
Username + password (10+ chars), Argon2id, per-IP rate limits, per-account
lockout (5 fails, then 1m doubling to 60m). Access token 15 min, refresh
30 days, rotating with reuse detection (replay kills the family). Login
revokes other sessions. Recovery code shown once at register, hashed at
rest, single-use, regenerable in Profile (old code dies immediately).
Register accepts an optional IANA `timezone`.

Pairing: `POST /v1/pairing/create|join|regenerate`, `POST /v1/pairing/unlink`.
8-char code from a 31-char unambiguous alphabet, SHA-256 at rest, single-use,
24h expiry, 5 join attempts/15min/IP, generic error for every failure.
Regenerate makes the old code inert and disconnects both sides; house data is
kept, and joining with the new code reactivates both. Unlink ends the house
for both and deletes everything shared in it (media objects from R2
best-effort, then every couple-owned row); both accounts stay and either
partner can create or join a new house. `DELETE /v1/me` (body: password)
deletes an account and is refused with `409 unlink_first` while the caller
still has a house.

House core: `GET|DELETE /v1/me`, `PUT /v1/me/timezone`,
`PUT /v1/me/anniversary`, `PUT /v1/me/first-run`, `PUT /v1/me/character`,
`GET|POST /v1/spark/today`, `GET /v1/quizzes`,
`GET|POST /v1/quizzes/{id}`,
`GET /v1/streak`, `POST /v1/streak/repair`,
`POST|DELETE /v1/push/register`, `GET /v1/ws`, `GET /health`.
`/v1/me` and `/v1/streak` include `day` (the couple day) and both partners'
timezones; `/v1/me` also carries `together_since` (the anniversary, or the
house's creation date while none is set), `anniversary` (the raw value,
null when unset), `days_together` (inclusive, same couple day), and the
partner's `last_seen_at` plus `online` (seen within two minutes; `/v1/me`
stamps the caller's own last seen). `/v1/me` also returns `character`
(`robin`, `sparrow`, `owl` or `swan`), the partner's `character`, and
`house_name`.

First-run: `PUT /v1/me/first-run` (body: `character`, optional
`house_name` up to 40 chars, optional `surprise` up to 500 chars) is for
an unpaired account. The character and house name go on `/v1/me`; the
house name fills a blank house on pair. A saved `surprise` is held on the
account and delivered as a love note from that partner when pairing
succeeds, then cleared, so it is sent only once. `PUT /v1/me/character`
(body: `character`) changes the pick at any time.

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

Drawings: `POST|GET /v1/drawings`, `DELETE /v1/drawings/{id}`
(author only, deletes the media row and the R2 object with it). A drawing
is `{media_id, caption?}`; the media must be `ready` and uploaded by the
caller. The list is newest first with the media's short-lived download URL.

Location: `PUT|GET|DELETE /v1/location` (audit M4: latest point only, one
row per partner, overwritten, deleted when sharing is switched off). `PUT`
takes `{lat, lng}` with range checks and a 240/hour limit; `GET` returns
the partner's latest point and `updated_at`, or null.

Date ideas: `GET /v1/ideas` returns the deck (the five shared seed ideas
plus any written for this house) with both partners' votes.
`POST /v1/ideas/vote` `{idea, liked}` overwrites my vote; when the vote
makes a match, the bucket item is inserted once, tied to the idea.
`POST /v1/ideas/more` asks the AI endpoint for a batch for this house
(8 a day), sending it idea text only. `GET /v1/ideas/state` stays for
older clients. 600 votes/hour/user.

Advent: `GET /v1/advent` returns the house's opened doors; `POST
/v1/advent/{day}/open` opens a December day, and `POST
/v1/advent/{day}/done` marks it done, both visible on both phones.

Generated content: `POST /v1/quizzes/more` writes one five-question pack,
`GET /v1/charades/words` returns the shared prompts plus this house's, and
`POST /v1/charades/more` writes twelve more. `POST /v1/ideas/weekly` writes
one idea from the house's likes, at most one a week.

Shared game state: `POST /v1/games/{id}/state` saves an in-progress board
without changing whose turn it is (Charades rounds, Word Connect bonus
words, Shikaku lift and undo). `/turn` keeps handling actual moves.

Coins (economy): `GET /v1/economy` (read-only: balances you/partner/
house, the three levels you/partner/Pip with XP, into-level and title, Pip's
accessory and habitat, weekly goal progress, earn/xp config, pending
promises), `GET /v1/economy/ledger`, `POST /v1/economy/jar`
(`{amount, idem}`), `PUT /v1/pip` (`{accessory, habitat}`), `GET /v1/shop`,
`POST /v1/shop/buy` (`{item_key, target, pay_from, idem}`),
`POST /v1/shop/custom`, `DELETE /v1/shop/custom/{id}`,
`POST /v1/shop/custom/{id}/buy` (`{idem}`), `GET /v1/promises`,
`POST /v1/promises/{id}` (`{action, starts_at?}` with accept/decline/cancel/
schedule/redeem). `coin_ledger` is the truth: balances are `SUM(delta)`,
every reward carries an idempotency key unique per recipient (`recipient_key`
= user id or `house`), purchases and promise actions cache their response in
`economy_requests` so a replay returns the original response without new
ownership rows, and daily caps count rows on the couple timezone day. Earn
hooks run on Spark-both-answered, note, drawing, memory, plan done, streak
milestone, weekly goal and game finish; `GET` never writes. The hourly
`economy::reconcile_loop` (spawned in `main.rs`) expires stale promises with
a refund, cancels idle active games, and re-checks weekly goals. Promise
states: purchased → accepted (recipient) | declined + refund (recipient) |
cancelled + refund (buyer) | expired + refund (system); accepted → scheduled
(creates the linked plan); scheduled → completed (recipient redeems, or
ticks the plan done) | accepted (plan cancelled or deleted). Env/config:
`eco_config` rows `earn`, `xp`, `daily_caps`, `weekly_goal`,
`streak_milestones`, `promise_expiry_days`, `game_min_turns`,
`game_min_seconds`, `game_idle_days`, `live_game_kinds`, `custom_reward_max`.
Levels: level 1 at 0 XP; level n costs 100 + 25(n−1); Pip's level is the
combined couple XP.

Games: `POST|GET /v1/games` (`?status=`, `?kind=`),
`GET /v1/games/summary`, `GET /v1/games/{id}`,
`GET /v1/games/{id}/turns?after_seq=&limit=`,
`POST /v1/games/{id}/accept|decline|cancel|turn|resign|finish`,
`GET /v1/games/characters`, `POST /v1/games/{id}/lock`.
Generic games store client-shaped state and enforce turn order, version checks and size limits.
Create makes an invite (`first_turn: "me"|"partner"`), partner accepts
to activate. A turn is `{move, state, expected_version, next_turn?}`:
only the player whose turn it is, version must match (optimistic
concurrency), `next_turn` is `partner` (default), `me`, or `none`
(either may move next, for co-op). State max 32KB, move max 8KB.

Battleship and Guess Who are server-managed. The host sends a validated
`secret` with create; the accepting player sends theirs to `/lock`. The
second player to lock gets the first turn. Fleets and character picks are
stored in `game_secrets`; owner-only create, lock and game-GET responses may
include `my_secret`. Public state, lists and turn logs contain no private setup.
The server checks straight non-overlapping Battleship fleets (carrier 5,
battleship 4, cruiser 3, submarine 3, patrol boat 2; touching is legal) and
computes every shot, naming a ship only on the shot that sinks it. A
Battleship `{"type":"pass"}` is a wasted shot. Guess Who moves are `ask`,
`eliminate`, `pass` and `guess`: answers come from `gw_characters`, the same
trait question cannot be asked twice, hair colour never matches a bald pick,
and `eliminate` carries the caller's whole list and is accepted on either
turn without ending it. Asking and eliminating keep the turn; only `pass`
and `guess` hand it over. On a terminal move or resignation, both secrets
are revealed in public state and deleted; decline, cancel and idle
cancellation also delete them. Generic `/finish` cannot end these games.
Maze Chase (`maze_chase`, game 20) is live on both phones at once. Routes:
`GET /v1/games/{id}/maze` (map, snapshot, this phone's slot),
`POST …/maze/join` (arrival; the second phone starts the countdown),
`POST …/maze/input` (`{inputs}` of wanted `dir` and `ability` triggers only),
`POST …/maze/beat` (heartbeat for pause and cleanup). The server simulates
at 20 ticks a second and owns positions, speeds, collision, orbs, the cherry,
power mode, capture, the exit, the clock and the winner; clients cannot send
positions or declare an outcome. One match per couple is open at a time. Three
maps are authored in `server/src/maze.rs` (Classic, Crossroads, Deadlock).
Round one roles come from the invite; round two swaps them, and the match
result uses round wins, orbs banked as runner, then capture time, with a draw
allowed. Snapshots go to the couple's room at 10 Hz (every other 50ms tick);
`game_turns` holds only public milestones and no raw input. Finish,
turn and the sealed-game paths reject Maze Chase as server-managed, and no
Coins are paid for a match.

Finish takes `winner: "me"|"partner"|"draw"`. Summary is the running
score per kind from the caller's point of view. Kinds: pairfall, 2048,
block_bloom, charades, tower_together, four_in_a_row, sling_puck,
crushwords, find_the_match, chess, dots_and_boxes, number_connect,
hangman, table_tennis, darts_301, word_connect, shikaku, battleship,
guess_who, maze_chase. Every game row
carries `my_turn`, `mine` (I made it) and `i_won`; `games_get` adds
`turn_count`.

Push: `POST|DELETE /v1/push/register` stores and drops the device token
(`DELETE` runs on sign out). Wake-ups are FCM data-only messages whose
entire payload is `{"type": "...", "id": "<opaque>"}`: never content, names,
or location (audit M2); the app fetches from this server and composes
display text locally. Types: `pairing`, `spark` (id = couple day), `quiz`
(id = pack id), `note`, `drawing`, `plan`, `bucket`, `memory`, `unlink`,
`game_invite`, `game_accepted`, `game_turn`, `game_finished` (id = object
UUID). Edits and deletes do not notify. A token FCM reports UNREGISTERED is
deleted. Unconfigured FCM: sends are no-ops, nothing else changes.

WebSocket: `Authorization: Bearer ...` on upgrade, room from the session.
Client sends `{"type":"stroke"|"text"|"clear","payload":{...}}`,
`{"type":"game","payload":{...}}` (live-game relay, not persisted), or
`{"type":"ping"}`. Server sends `presence`, `canvas_snapshot` (last 200
events), `{"type":"maze","payload":...}` live-match snapshots, and relays
partner events with `from`. Create, accept, decline, cancel, turn, resign and
finish also send
`{"type":"game","payload":{"event":"invited|accepted|declined|cancelled|turn|finished","game_id":"..."}}`
into the room, to everyone but the actor. 16KB max message,
900 msgs/min, 120s idle timeout.

## Configuration

Environment only; see `.env.example` for names; `docker compose up -d`
deploys. Optional integrations degrade gracefully: no
`FCM_SERVICE_ACCOUNT_FILE` means no push, missing `R2_MEDIA_*` means
media endpoints answer 503, and no `AI_BASE_URL` means new-idea requests
answer 503 while the deck keeps its own ideas. Startup logs say which
are enabled.

## Deploy and rollback

Deploy from the checkout compose runs from: `cd server && docker compose
up -d --build` on a clean tree. Migrations compile into the binary and run
on boot, so code and schema ship together; when a release adds a migration
file, run `sudo /usr/local/bin/birdhouse-backup` first, so a failed migrate
does not lose everything written since the 03:17 nightly.

Rollback: check out the last good commit in that checkout and build again.
Schema is expand-only: never edit an applied migration (checksum mismatch
refuses to start), roll back with a new migration instead.

Backups: root crontab runs `birdhouse-backup` nightly at 03:17 — pg_dump,
gzip, age-encrypted into the R2 backup bucket with a 30-day lifecycle, so
a compromised box cannot delete old copies. Restore was tested 2026-12-30:
a fresh dump restored into a scratch database with every table's row count
matching the live database exactly. The age private key lives off the box;
decrypting a backup needs it.

## Run locally

Needs Postgres. `DATABASE_URL=postgres://... cargo run` applies
migrations on boot and binds `BIND_ADDR` (default `127.0.0.1:8080`).
Tests: the unit tests in `src/` plus `tests/economy.rs`, which needs a
real Postgres (`TEST_DATABASE_URL`, command in the root README); CI runs
both on every push. Otherwise verify by running the real service and
walking the deploy checklist.

## Not built yet (deliberate)

- Every board syncs through `/v1/games` or the socket relay; none are
  local only.
- Live Distance is text only: no map tile service, no third-party SDK.
- One house per user for life no longer holds: unlink ends and deletes the
  house, so a partner can pair again.
