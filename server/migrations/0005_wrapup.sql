-- Wrap-up schema: settable anniversary, last seen, latest location, saved
-- drawings, and letting a user belong to a house again after unlink.

-- Anniversary: day one of the couple. NULL = use created_at (the day the
-- house was made), which is what /v1/me answered before this migration.
ALTER TABLE couples ADD COLUMN anniversary DATE;

-- Last seen: stamped on /v1/me and on canvas WebSocket connect. Online
-- means seen within the last two minutes.
ALTER TABLE couple_members ADD COLUMN last_seen_at TIMESTAMPTZ;

-- One house per user for life is dropped: unlink removes the membership
-- rows and deletes the house's data, so both partners can create or join
-- a new house afterwards. A user still has at most one active house:
-- pairing_create refuses while house_id is set.
ALTER TABLE couple_members DROP CONSTRAINT couple_members_user_id_key;
CREATE INDEX couple_members_user_idx ON couple_members (user_id);

-- Latest location only (audit M4): one row per partner, overwritten on
-- each update, deleted when sharing is switched off.
CREATE TABLE locations (
    couple_id  UUID NOT NULL REFERENCES couples(id),
    user_id    UUID NOT NULL REFERENCES users(id),
    lat        DOUBLE PRECISION NOT NULL CHECK (lat BETWEEN -90 AND 90),
    lng        DOUBLE PRECISION NOT NULL CHECK (lng BETWEEN -180 AND 180),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, user_id)
);

-- Saved drawings: a PNG in the private media bucket, listed for both
-- partners. The handler deletes the R2 object and the media row with it.
CREATE TABLE drawings (
    id         UUID PRIMARY KEY,
    couple_id  UUID NOT NULL REFERENCES couples(id),
    author_id  UUID NOT NULL REFERENCES users(id),
    media_id   UUID NOT NULL UNIQUE REFERENCES media_objects(id) ON DELETE CASCADE,
    caption    TEXT CHECK (caption IS NULL OR char_length(caption) <= 200),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX drawings_couple_idx ON drawings (couple_id, created_at DESC);
