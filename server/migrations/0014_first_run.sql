-- First-run setup: each partner picks a character, names the house and can
-- leave one surprise. The surprise is delivered as a love note when the two
-- accounts pair, then cleared. The house name is a pending name on users
-- until a house exists to carry it.
ALTER TABLE users ADD COLUMN character      TEXT;
ALTER TABLE users ADD COLUMN house_name     TEXT;
ALTER TABLE users ADD COLUMN first_surprise TEXT;
ALTER TABLE couples ADD COLUMN house_name   TEXT;
