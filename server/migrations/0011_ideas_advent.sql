-- Date ideas move to the server so a house can get new ones without an
-- app update: the hand-written five are shared by every house (couple_id
-- NULL), and ideas written for one house by the AI endpoint belong to it.
-- Ids stay the opaque slugs the votes already use.
CREATE TABLE date_ideas (
    id         TEXT PRIMARY KEY CHECK (char_length(id) BETWEEN 1 AND 64),
    couple_id  UUID REFERENCES couples(id) ON DELETE CASCADE,
    title      TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 300),
    duration   TEXT CHECK (duration IS NULL OR char_length(duration) <= 40),
    source     TEXT NOT NULL CHECK (source IN ('seed', 'ai')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX date_ideas_couple_idx ON date_ideas (couple_id, created_at);

INSERT INTO date_ideas (id, couple_id, title, duration, source, created_at) VALUES
 ('cook-along', NULL, 'Cook the same recipe, cameras on, the loser washes up on call.', 'About 2 hours', 'seed', '2026-01-01T00:00:01Z'),
 ('same-film', NULL, 'Same film, press play on three. Stay on call, no pausing without asking.', 'One evening', 'seed', '2026-01-01T00:00:02Z'),
 ('guided-walk', NULL, 'One of you walks, the other picks every turn. End where the road decides.', 'About an hour', 'seed', '2026-01-01T00:00:03Z'),
 ('video-tour', NULL, 'Show each other one street, one market or one view on video, narrated like a tour only you get.', '20 minutes', 'seed', '2026-01-01T00:00:04Z'),
 ('song-week', NULL, 'Send each other a song a week and listen together on call once.', 'A week', 'seed', '2026-01-01T00:00:05Z');

-- A match lands on the bucket list by itself, once: the idea id ties the
-- row to the idea so a second like or a re-vote never adds it again.
ALTER TABLE bucket_items ADD COLUMN idea_id TEXT;
CREATE UNIQUE INDEX bucket_items_idea_uniq
    ON bucket_items (couple_id, idea_id) WHERE idea_id IS NOT NULL;

-- The advent calendar, shared: a door opened on one phone is open on the
-- other, and "done" records that the house actually did what it said.
CREATE TABLE advent_doors (
    couple_id UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    year      INT NOT NULL CHECK (year BETWEEN 2020 AND 2200),
    day       INT NOT NULL CHECK (day BETWEEN 1 AND 24),
    opened_by UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    opened_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    done_by   UUID REFERENCES users(id) ON DELETE SET NULL,
    done_at   TIMESTAMPTZ,
    PRIMARY KEY (couple_id, year, day)
);
