-- Birdhouse schema. Every couple-owned row carries couple_id; handlers derive
-- it from the session only, never from the request payload (audit H4).
CREATE TABLE users (
    id             UUID PRIMARY KEY,
    username       TEXT NOT NULL,
    username_lower TEXT NOT NULL UNIQUE,
    password_hash  TEXT NOT NULL,          -- Argon2id PHC string
    recovery_hash  TEXT NOT NULL,          -- Argon2id PHC string, replaced on regenerate
    failed_logins  INT  NOT NULL DEFAULT 0,
    locked_until   TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE couples (
    id                UUID PRIMARY KEY,
    streak_count      INT  NOT NULL DEFAULT 0,
    streak_last_day   DATE,
    freezes           INT  NOT NULL DEFAULT 0 CHECK (freezes BETWEEN 0 AND 2),
    repair_deadline   DATE,                -- day by which a missed day can be repaired
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- One house per user, at the time of this migration. Regenerate flips
-- active=false for both members; re-pairing flips both back. Later migrations
-- (0005) let unlink delete the house and its rows, so this 'never deleted'
-- comment is historical: see 0005_wrapup.sql.
CREATE TABLE couple_members (
    couple_id UUID NOT NULL REFERENCES couples(id),
    user_id   UUID NOT NULL UNIQUE REFERENCES users(id),
    active    BOOLEAN NOT NULL DEFAULT true,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, user_id)
);

-- Only the SHA-256 hash of a code is stored (audit H1). Single-use, 24h life.
CREATE TABLE pairing_codes (
    id              UUID PRIMARY KEY,
    couple_id       UUID NOT NULL REFERENCES couples(id),
    creator_id      UUID NOT NULL REFERENCES users(id),
    code_hash       TEXT NOT NULL UNIQUE,
    expires_at      TIMESTAMPTZ NOT NULL,
    used_at         TIMESTAMPTZ,
    failed_attempts INT NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX pairing_codes_couple_idx ON pairing_codes (couple_id);

-- Opaque tokens, SHA-256 hashed at rest. Refresh rotation keeps the old row
-- with revoked_reason='rotated' so a replay is detectable (audit H2).
CREATE TABLE sessions (
    id                UUID PRIMARY KEY,
    user_id           UUID NOT NULL REFERENCES users(id),
    family_id         UUID NOT NULL,
    access_hash       TEXT NOT NULL UNIQUE,
    access_expires_at TIMESTAMPTZ NOT NULL,
    refresh_hash      TEXT NOT NULL UNIQUE,
    refresh_expires_at TIMESTAMPTZ NOT NULL,
    revoked_at        TIMESTAMPTZ,
    revoked_reason    TEXT,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX sessions_user_idx   ON sessions (user_id);
CREATE INDEX sessions_family_idx ON sessions (family_id);

-- Content as data: packs and sparks ship by inserting rows, no app release.
CREATE TABLE content_packs (
    id        TEXT PRIMARY KEY,            -- slug, e.g. 'everyday-us'
    title     TEXT NOT NULL,
    version   INT  NOT NULL DEFAULT 1,
    sort      INT  NOT NULL DEFAULT 0,
    active    BOOLEAN NOT NULL DEFAULT true,
    questions JSONB NOT NULL               -- [{prompt, options:[..]}]
);

CREATE TABLE sparks (
    id      TEXT PRIMARY KEY,
    prompt  TEXT NOT NULL,
    version INT NOT NULL DEFAULT 1,
    sort    INT NOT NULL DEFAULT 0,
    active  BOOLEAN NOT NULL DEFAULT true
);

-- Sealed answers: rows exist per partner; the API only serialises the
-- partner's row once both rows exist for the day/pack (audit H4).
CREATE TABLE spark_answers (
    couple_id  UUID NOT NULL REFERENCES couples(id),
    day        DATE NOT NULL,
    spark_id   TEXT NOT NULL REFERENCES sparks(id),
    user_id    UUID NOT NULL REFERENCES users(id),
    answer     TEXT NOT NULL CHECK (char_length(answer) <= 2000),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, day, user_id)
);

CREATE TABLE quiz_answers (
    couple_id  UUID NOT NULL REFERENCES couples(id),
    pack_id    TEXT NOT NULL REFERENCES content_packs(id),
    user_id    UUID NOT NULL REFERENCES users(id),
    answers    JSONB NOT NULL,             -- [choice_index, ...]
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, pack_id, user_id)
);

-- Canvas strokes/text elements, relayed live and kept so a reconnecting
-- partner sees the current doodle. Payload is client-shaped JSON, capped.
CREATE TABLE canvas_events (
    id         UUID PRIMARY KEY,
    couple_id  UUID NOT NULL REFERENCES couples(id),
    author_id  UUID NOT NULL REFERENCES users(id),
    kind       TEXT NOT NULL CHECK (kind IN ('stroke', 'text', 'clear')),
    payload    JSONB NOT NULL,
    day        DATE NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX canvas_events_couple_idx ON canvas_events (couple_id, created_at DESC);

-- FCM wake-up only: token stored here, payloads carry type + opaque id only.
CREATE TABLE push_tokens (
    user_id    UUID PRIMARY KEY REFERENCES users(id),
    token      TEXT NOT NULL,
    platform   TEXT NOT NULL DEFAULT 'android',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
