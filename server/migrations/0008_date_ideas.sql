-- Date ideas (spec 9): each partner swipes the shared list separately and
-- votes on an opaque idea id the client chooses. The server never checks
-- the id against content, only its length. One row per (couple, user,
-- idea); a re-vote overwrites. An idea both partners liked is a match,
-- which the client derives from the two votes.

CREATE TABLE date_idea_votes (
    couple_id  UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    user_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    idea_id    TEXT NOT NULL CHECK (char_length(idea_id) BETWEEN 1 AND 64),
    liked      BOOLEAN NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, user_id, idea_id)
);
CREATE INDEX date_idea_votes_couple_idx ON date_idea_votes (couple_id, idea_id);
