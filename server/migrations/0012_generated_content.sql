-- Content the house can grow without an app release: charades prompts
-- (seed plus AI-written for one house) and quiz packs written by the AI
-- endpoint. Existing seed ids stay stable.
CREATE TABLE charades_words (
    id         TEXT PRIMARY KEY CHECK (char_length(id) BETWEEN 1 AND 64),
    couple_id  UUID REFERENCES couples(id) ON DELETE CASCADE,
    prompt     TEXT NOT NULL CHECK (char_length(prompt) BETWEEN 1 AND 80),
    hint       TEXT NOT NULL CHECK (char_length(hint) BETWEEN 1 AND 120),
    source     TEXT NOT NULL CHECK (source IN ('seed', 'ai')),
    active     BOOLEAN NOT NULL DEFAULT true,
    sort       INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX charades_words_couple_idx ON charades_words (couple_id, created_at);

INSERT INTO charades_words (id, couple_id, prompt, hint, source, sort) VALUES
 ('house', NULL, 'house', 'somewhere you both want to live', 'seed', 10),
 ('bicycle', NULL, 'bicycle', 'two wheels, no engine', 'seed', 20),
 ('rain', NULL, 'rain', 'look up and it finds you', 'seed', 30),
 ('birthday-cake', NULL, 'birthday cake', 'candles, then a wish', 'seed', 40),
 ('fishing', NULL, 'fishing', 'patience by the water', 'seed', 50),
 ('dancing', NULL, 'dancing', 'music you can see', 'seed', 60),
 ('airplane', NULL, 'airplane', 'it crosses the distance', 'seed', 70),
 ('garden', NULL, 'garden', 'things grow here slowly', 'seed', 80),
 ('snowman', NULL, 'snowman', 'built in winter, gone by spring', 'seed', 90),
 ('cooking-soup', NULL, 'cooking soup', 'a big pot and a long spoon', 'seed', 100),
 ('reading', NULL, 'reading', 'a quiet trip without moving', 'seed', 110),
 ('swimming', NULL, 'swimming', 'the pool, the sea, the splash', 'seed', 120),
 ('tent', NULL, 'tent', 'a house you carry', 'seed', 130),
 ('train', NULL, 'train', 'it runs on two long lines', 'seed', 140),
 ('sleeping-cat', NULL, 'sleeping cat', 'curled up, dreaming', 'seed', 150),
 ('baking-bread', NULL, 'baking bread', 'flour, heat, patience', 'seed', 160),
 ('kite', NULL, 'kite', 'it flies but stays on a string', 'seed', 170),
 ('lighthouse', NULL, 'lighthouse', 'it warns the ships at night', 'seed', 180),
 ('picnic', NULL, 'picnic', 'a blanket and food outside', 'seed', 190),
 ('brushing-teeth', NULL, 'brushing teeth', 'twice a day, minty', 'seed', 200),
 ('umbrella', NULL, 'umbrella', 'it opens when the sky does', 'seed', 210),
 ('camera', NULL, 'camera', 'it keeps the moment', 'seed', 220),
 ('bridge', NULL, 'bridge', 'it joins two sides', 'seed', 230),
 ('moon', NULL, 'moon', 'it watches the night shift', 'seed', 240);
