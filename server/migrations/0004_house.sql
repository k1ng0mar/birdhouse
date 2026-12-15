-- House features: media, love notes, plans, bucket list, memories, games,
-- plus per-partner timezones for the streak day. Every couple-owned row
-- carries couple_id; handlers derive it from the session only, never from
-- the request payload (audit H4). Object ids are UUIDv4 (unguessable).

-- IANA name, e.g. 'Africa/Lagos', 'Europe/Brussels'. NULL = not set yet;
-- the streak day then falls back to STREAK_UTC_OFFSET_MINUTES for that
-- partner (see src/streak.rs couple_day).
ALTER TABLE users ADD COLUMN timezone TEXT;

-- Media objects in the private R2 bucket. The row is created when an
-- upload URL is presigned (status 'pending'); it becomes 'ready' only
-- after the server HEADs the object and size/type match what was
-- presigned (audit M1). 'rejected' = uploaded object did not match.
-- object_key is couples/{couple_id}/{uuid}: scoped per couple, random
-- name, no filename or date in the key.
CREATE TABLE media_objects (
    id             UUID PRIMARY KEY,
    couple_id      UUID NOT NULL REFERENCES couples(id),
    uploader_id    UUID NOT NULL REFERENCES users(id),
    object_key     TEXT NOT NULL UNIQUE,
    content_type   TEXT NOT NULL,
    content_length BIGINT NOT NULL CHECK (content_length > 0),
    status         TEXT NOT NULL DEFAULT 'pending'
                   CHECK (status IN ('pending', 'ready', 'rejected')),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    ready_at       TIMESTAMPTZ
);
CREATE INDEX media_objects_couple_idx ON media_objects (couple_id, created_at DESC);

CREATE TABLE love_notes (
    id         UUID PRIMARY KEY,
    couple_id  UUID NOT NULL REFERENCES couples(id),
    author_id  UUID NOT NULL REFERENCES users(id),
    body       TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 2000),
    read_at    TIMESTAMPTZ,            -- set when the partner marks it read
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX love_notes_couple_idx ON love_notes (couple_id, created_at DESC);

CREATE TABLE plans (
    id         UUID PRIMARY KEY,
    couple_id  UUID NOT NULL REFERENCES couples(id),
    author_id  UUID NOT NULL REFERENCES users(id),
    title      TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
    notes      TEXT CHECK (notes IS NULL OR char_length(notes) <= 2000),
    location   TEXT CHECK (location IS NULL OR char_length(location) <= 200),
    starts_at  TIMESTAMPTZ NOT NULL,
    ends_at    TIMESTAMPTZ,
    status     TEXT NOT NULL DEFAULT 'planned'
               CHECK (status IN ('planned', 'done', 'cancelled')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX plans_couple_idx ON plans (couple_id, starts_at);

CREATE TABLE bucket_items (
    id          UUID PRIMARY KEY,
    couple_id   UUID NOT NULL REFERENCES couples(id),
    author_id   UUID NOT NULL REFERENCES users(id),
    title       TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
    notes       TEXT CHECK (notes IS NULL OR char_length(notes) <= 2000),
    target_date DATE,
    done_at     TIMESTAMPTZ,
    done_by     UUID REFERENCES users(id),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX bucket_items_couple_idx ON bucket_items (couple_id, created_at);

CREATE TABLE memories (
    id          UUID PRIMARY KEY,
    couple_id   UUID NOT NULL REFERENCES couples(id),
    author_id   UUID NOT NULL REFERENCES users(id),
    title       TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
    body        TEXT CHECK (body IS NULL OR char_length(body) <= 5000),
    happened_on DATE NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX memories_couple_idx ON memories (couple_id, happened_on DESC);

CREATE TABLE memory_media (
    memory_id UUID NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
    media_id  UUID NOT NULL REFERENCES media_objects(id) ON DELETE CASCADE,
    sort      INT  NOT NULL DEFAULT 0,
    PRIMARY KEY (memory_id, media_id)
);

-- Games: the server stores state and enforces turn order; game rules live
-- in the client. state is client-shaped JSON (capped in the handler).
-- version is the optimistic-concurrency counter: a turn must name the
-- version it saw, so two devices cannot both move.
CREATE TABLE games (
    id           UUID PRIMARY KEY,
    couple_id    UUID NOT NULL REFERENCES couples(id),
    kind         TEXT NOT NULL,
    status       TEXT NOT NULL DEFAULT 'invited'
                 CHECK (status IN ('invited', 'active', 'finished', 'declined', 'cancelled')),
    created_by   UUID NOT NULL REFERENCES users(id),
    current_turn UUID REFERENCES users(id),
    state        JSONB NOT NULL DEFAULT '{}'::jsonb,
    version      INT  NOT NULL DEFAULT 1,
    winner_id    UUID REFERENCES users(id),
    is_draw      BOOLEAN NOT NULL DEFAULT false,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at  TIMESTAMPTZ
);
CREATE INDEX games_couple_idx ON games (couple_id, updated_at DESC);

CREATE TABLE game_turns (
    id         UUID PRIMARY KEY,
    game_id    UUID NOT NULL REFERENCES games(id),
    couple_id  UUID NOT NULL REFERENCES couples(id),  -- denormalised for isolation queries
    player_id  UUID NOT NULL REFERENCES users(id),
    seq        INT  NOT NULL,
    move       JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (game_id, seq)
);
CREATE INDEX game_turns_game_idx ON game_turns (game_id, seq);
