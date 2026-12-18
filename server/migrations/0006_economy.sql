-- Love Coins (plan v2): coin ledger, affection XP, server-owned economy
-- config, shop, ownership, promises and custom rewards.
-- Balance is always SUM(delta) over coin_ledger; the ledger is the truth.

ALTER TABLE couples ADD COLUMN pip_accessory TEXT;
ALTER TABLE couples ADD COLUMN pip_habitat TEXT;

-- Tunable values: reward amounts, caps, prices live in shop_items, level
-- curve is in code. Rebalance with SQL, no app release.
CREATE TABLE eco_config (
    key        TEXT PRIMARY KEY,
    value      JSONB NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO eco_config (key, value) VALUES
('earn', '{"daily_spark":20,"note":5,"drawing":5,"plan_done":10,"memory":5,"weekly_goal":60,"streak_milestone":25,"arcade_play":10,"arcade_win":5}'::jsonb),
('xp', '{"daily_spark":10,"note":5,"drawing":5,"plan_done":5,"memory":5,"weekly_goal":30,"streak_milestone":25,"arcade_play":5,"arcade_win":5,"gift_sent":10}'::jsonb),
('daily_caps', '{"note":2,"drawing":2,"plan_done":3,"memory":2,"arcade_play":3,"gift_sent":5}'::jsonb),
('weekly_goal', '{"target":3}'::jsonb),
('streak_milestones', '[7,14,30,60,100,365]'::jsonb),
('promise_expiry_days', '14'::jsonb),
('game_min_turns', '2'::jsonb),
('game_min_seconds', '90'::jsonb),
('game_idle_days', '7'::jsonb),
('live_game_kinds', '["sling_puck","table_tennis"]'::jsonb),
('custom_reward_max', '1000'::jsonb);

-- Every balance change is a row. recipient_key is the user id text for a
-- personal wallet or 'house' for the shared jar, so dual-partner rewards
-- get two rows and the house wallet has its own idempotency key space.
CREATE TABLE coin_ledger (
    id            UUID PRIMARY KEY,
    couple_id     UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    wallet        TEXT NOT NULL CHECK (wallet IN ('personal','house')),
    user_id       UUID REFERENCES users(id) ON DELETE CASCADE,
    recipient_key TEXT NOT NULL,
    delta         INT  NOT NULL,
    base_delta    INT  NOT NULL,
    multiplier    NUMERIC(4,2) NOT NULL DEFAULT 1.00,
    kind          TEXT NOT NULL
                  CHECK (kind IN ('earn','spend','refund','jar_deposit','jar_credit')),
    reason        TEXT NOT NULL,
    idem_key      TEXT NOT NULL,
    ref_id        UUID,
    day           DATE NOT NULL, -- couple timezone day (never server time)
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (couple_id, recipient_key, idem_key),
    CHECK ((wallet = 'personal') = (recipient_key <> 'house')),
    CHECK ((wallet = 'personal') = (user_id IS NOT NULL)),
    CHECK ((kind IN ('earn','refund','jar_credit') AND delta > 0)
        OR (kind IN ('spend','jar_deposit') AND delta < 0)),
    CHECK (base_delta <> 0)
);
CREATE INDEX coin_ledger_couple_idx ON coin_ledger (couple_id, created_at DESC);
CREATE INDEX coin_ledger_user_day_idx ON coin_ledger (couple_id, user_id, reason, day);

-- Permanent per-partner XP. Never spent, never decremented.
CREATE TABLE affection_xp (
    id          UUID PRIMARY KEY,
    couple_id   UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    points      INT  NOT NULL CHECK (points > 0),
    base_points INT  NOT NULL CHECK (base_points > 0),
    multiplier  NUMERIC(4,2) NOT NULL DEFAULT 1.00,
    reason      TEXT NOT NULL,
    idem_key    TEXT NOT NULL,
    day         DATE NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (couple_id, user_id, idem_key)
);
CREATE INDEX affection_xp_couple_idx ON affection_xp (couple_id, user_id);

-- Idempotent request responses (purchases, jar moves, promise actions):
-- a replayed idem_key returns the stored response verbatim.
CREATE TABLE economy_requests (
    couple_id  UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    user_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    idem_key   TEXT NOT NULL,
    kind       TEXT NOT NULL,
    response   JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, user_id, idem_key)
);

CREATE TABLE shop_items (
    key         TEXT PRIMARY KEY,
    category    TEXT NOT NULL CHECK (category IN ('pip','look','promise')),
    title       TEXT NOT NULL,
    description TEXT NOT NULL,
    price       INT  NOT NULL CHECK (price > 0),
    grant_key   TEXT NOT NULL,
    sort        INT  NOT NULL DEFAULT 0,
    active      BOOLEAN NOT NULL DEFAULT true
);

INSERT INTO shop_items (key, category, title, description, price, grant_key, sort) VALUES
('acc_scarf', 'pip', 'Scarf', 'A warm scarf for Pip on cold mornings.', 150, 'acc:scarf', 10),
('acc_hat', 'pip', 'Sun hat', 'Wide-brimmed, for the long summer walks.', 150, 'acc:hat', 20),
('acc_glasses', 'pip', 'Glasses', 'Round frames, very studious.', 120, 'acc:glasses', 30),
('acc_backpack', 'pip', 'Backpack', 'For the trips you will take together.', 180, 'acc:backpack', 40),
('acc_crown', 'pip', 'Crown', 'Pip, undisputed monarch of the house.', 250, 'acc:crown', 50),
('hab_night', 'pip', 'Night sky', 'A starry night behind Pip.', 200, 'hab:night', 60),
('hab_garden', 'pip', 'Garden', 'Soft green hills for him to hop around.', 200, 'hab:garden', 70),
('hab_sea', 'pip', 'Sea', 'A quiet shore with a slow tide.', 200, 'hab:sea', 80),
('look_midnight', 'look', 'Midnight', 'A near-black widget card with light text.', 150, 'look:midnight', 10),
('look_ember', 'look', 'Ember', 'A warm deep-orange widget card.', 150, 'look:ember', 20),
('look_tide', 'look', 'Tide', 'A deep cobalt widget card.', 150, 'look:tide', 30),
('look_grove', 'look', 'Grove', 'A deep citron widget card.', 150, 'look:grove', 40),
('promise_movie', 'promise', 'Movie night voucher', 'Your partner chooses a film for your next movie night together.', 250, 'promise:movie_night', 10),
('promise_dinner', 'promise', 'Virtual dinner date', 'Your partner plans and cooks a dinner with you on a call.', 200, 'promise:dinner_date', 20),
('promise_attention', 'promise', 'An uninterrupted hour', 'One full hour of undivided attention, on call or messaging.', 150, 'promise:attention_hour', 30),
('promise_voice', 'promise', 'A voice note made just for you', 'A long, recorded voice note about whatever your partner wants you to hear.', 80, 'promise:voice_note', 40),
('promise_pick', 'promise', 'You choose the next game', 'Your partner will play whatever game you pick next.', 100, 'promise:pick_next', 50),
('promise_letter', 'promise', 'Video love letter', 'A recorded video message just for you.', 120, 'promise:video_letter', 60),
('promise_future', 'promise', 'Future date voucher', 'A date to redeem when you finally meet in person.', 300, 'promise:future_date', 70);

-- Pip wardrobe and habitats: owned by the house, shared by both.
CREATE TABLE house_items (
    couple_id   UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    item_key    TEXT NOT NULL,
    acquired_by UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    source      TEXT NOT NULL CHECK (source IN ('buy','gift')),
    acquired_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, item_key)
);

-- Widget looks: personally owned, giftable; couple_id in the key so a user
-- can belong to a new house later.
CREATE TABLE user_items (
    couple_id   UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    item_key    TEXT NOT NULL,
    acquired_by UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    source      TEXT NOT NULL CHECK (source IN ('buy','gift')),
    acquired_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (couple_id, user_id, item_key)
);

CREATE TABLE custom_rewards (
    id          UUID PRIMARY KEY,
    couple_id   UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    created_by  UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    title       TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
    description TEXT CHECK (description IS NULL OR char_length(description) <= 1000),
    price       INT  NOT NULL CHECK (price BETWEEN 10 AND 1000),
    active      BOOLEAN NOT NULL DEFAULT true,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX custom_rewards_couple_idx ON custom_rewards (couple_id, created_at DESC);

CREATE TABLE promises (
    id               UUID PRIMARY KEY,
    couple_id        UUID NOT NULL REFERENCES couples(id) ON DELETE CASCADE,
    buyer_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    recipient_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    source_item      TEXT,
    custom_reward_id UUID REFERENCES custom_rewards(id) ON DELETE SET NULL,
    title            TEXT NOT NULL,
    description      TEXT,
    price_paid       INT  NOT NULL CHECK (price_paid > 0),
    state            TEXT NOT NULL
                     CHECK (state IN ('purchased','accepted','scheduled','completed','declined','cancelled','expired')),
    plan_id          UUID REFERENCES plans(id) ON DELETE SET NULL,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    accepted_at      TIMESTAMPTZ,
    scheduled_at     TIMESTAMPTZ,
    completed_at     TIMESTAMPTZ,
    closed_at        TIMESTAMPTZ
);
CREATE INDEX promises_couple_idx ON promises (couple_id, created_at DESC);
CREATE INDEX promises_plan_idx ON promises (plan_id);
