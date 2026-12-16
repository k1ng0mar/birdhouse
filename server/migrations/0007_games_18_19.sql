-- Games 18 and 19: Battleship and Guess Who (build spec 2026-12-16).
--
-- Both games keep a secret per partner (a fleet layout, a picked person)
-- that must never reach the other phone before the reveal. games.state holds
-- only public data, so every read of games is safe; the secret lives here and
-- is merged into a game's view for its owner alone (server/src/games1819.rs).
-- Nothing in the games endpoints ever serialises this table to the partner.

ALTER TABLE games ADD CONSTRAINT games_id_couple_unique UNIQUE (id, couple_id);

CREATE TABLE game_secrets (
    game_id    UUID NOT NULL,
    user_id    UUID NOT NULL,
    couple_id  UUID NOT NULL,
    secret     JSONB NOT NULL,
    locked_at  TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (game_id, user_id),
    FOREIGN KEY (game_id, couple_id) REFERENCES games(id, couple_id) ON DELETE CASCADE,
    FOREIGN KEY (couple_id, user_id) REFERENCES couple_members(couple_id, user_id) ON DELETE CASCADE
);
CREATE INDEX game_secrets_couple_idx ON game_secrets (couple_id);

-- Guess Who's thirty characters. Content is data, like quiz packs: a future
-- set ships as a migration, no app release. Traits are the source of truth
-- for both the server's answers and the client's faces.
CREATE TABLE gw_characters (
    id          TEXT PRIMARY KEY,
    sort        INT NOT NULL,
    name        TEXT NOT NULL UNIQUE,
    gender      TEXT NOT NULL CHECK (gender IN ('female', 'male')),
    skin        TEXT NOT NULL CHECK (skin IN ('light', 'medium', 'dark', 'deep')),
    hair        TEXT NOT NULL CHECK (hair IN ('long', 'short', 'curly', 'bun', 'bald')),
    hair_colour TEXT NOT NULL
                CHECK (hair_colour IN ('black', 'brown', 'blond', 'grey', 'red')),
    eyes        TEXT NOT NULL CHECK (eyes IN ('blue', 'green', 'brown', 'black')),
    glasses     BOOLEAN NOT NULL,
    headwear    BOOLEAN NOT NULL,
    facial_hair TEXT NOT NULL CHECK (facial_hair IN ('none', 'moustache', 'beard')),
    earrings    BOOLEAN NOT NULL
);

INSERT INTO gw_characters
    (id, sort, name, gender, skin, hair, hair_colour, eyes, glasses, headwear, facial_hair, earrings)
VALUES
 ('amara',  1, 'Amara', 'female', 'deep',   'long',  'black', 'brown', false, false, 'none',      true),
 ('ben',    2, 'Ben',   'male',   'light',  'short', 'brown', 'blue',  true,  false, 'none',      false),
 ('chidi',  3, 'Chidi', 'male',   'deep',   'short', 'black', 'black', false, false, 'beard',     false),
 ('dana',   4, 'Dana',  'female', 'medium', 'bun',   'brown', 'green', false, false, 'none',      true),
 ('elias',  5, 'Elias', 'male',   'medium', 'curly', 'black', 'brown', false, false, 'moustache', false),
 ('freya',  6, 'Freya', 'female', 'light',  'long',  'blond', 'blue',  false, false, 'none',      false),
 ('gus',    7, 'Gus',   'male',   'light',  'bald',  'grey',  'green', true,  false, 'moustache', false),
 ('hana',   8, 'Hana',  'female', 'medium', 'long',  'black', 'black', true,  false, 'none',      true),
 ('idris',  9, 'Idris', 'male',   'dark',   'short', 'black', 'brown', false, true,  'beard',     false),
 ('june',  10, 'June',  'female', 'light',  'short', 'grey',  'blue',  true,  false, 'none',      true),
 ('kofi',  11, 'Kofi',  'male',   'deep',   'curly', 'black', 'black', false, false, 'none',      false),
 ('lena',  12, 'Lena',  'female', 'light',  'bun',   'red',   'green', false, false, 'none',      true),
 ('mateo', 13, 'Mateo', 'male',   'medium', 'short', 'brown', 'brown', false, false, 'beard',     false),
 ('nia',   14, 'Nia',   'female', 'dark',   'curly', 'black', 'brown', false, false, 'none',      true),
 ('omar',  15, 'Omar',  'male',   'medium', 'short', 'black', 'black', true,  false, 'moustache', false),
 ('priya', 16, 'Priya', 'female', 'dark',   'long',  'black', 'brown', false, false, 'none',      true),
 ('quinn', 17, 'Quinn', 'female', 'light',  'short', 'red',   'green', true,  true,  'none',      false),
 ('ravi',  18, 'Ravi',  'male',   'dark',   'short', 'black', 'black', true,  false, 'none',      false),
 ('sofia', 19, 'Sofia', 'female', 'medium', 'long',  'brown', 'brown', false, true,  'none',      true),
 ('tariq', 20, 'Tariq', 'male',   'medium', 'curly', 'brown', 'green', false, false, 'beard',     false),
 ('uma',   21, 'Uma',   'female', 'dark',   'bun',   'black', 'black', true,  false, 'none',      true),
 ('victor',22, 'Victor','male',   'light',  'short', 'grey',  'blue',  false, false, 'moustache', false),
 ('wren',  23, 'Wren',  'female', 'light',  'curly', 'blond', 'blue',  false, true,  'none',      false),
 ('yusuf', 24, 'Yusuf', 'male',   'dark',   'bald',  'black', 'brown', false, true,  'beard',     false),
 ('zara',  25, 'Zara',  'female', 'medium', 'long',  'brown', 'green', true,  false, 'none',      true),
 ('alba',  26, 'Alba',  'female', 'light',  'long',  'brown', 'brown', false, false, 'none',      false),
 ('bodhi', 27, 'Bodhi', 'male',   'medium', 'bald',  'brown', 'black', true,  false, 'none',      false),
 ('cleo',  28, 'Cleo',  'female', 'dark',   'short', 'black', 'black', false, true,  'none',      true),
 ('dario', 29, 'Dario', 'male',   'light',  'curly', 'brown', 'blue',  false, false, 'none',      false),
 ('esme',  30, 'Esme',  'female', 'medium', 'short', 'blond', 'green', true,  false, 'none',      true);
