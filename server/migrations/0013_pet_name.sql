-- The bird's name is shared across both phones, and only a couple's
-- agreement sets it: one partner proposes, the other accepts. NULL until
-- they agree; the default "Pip" lives client-side.
ALTER TABLE couples ADD COLUMN pet_name              TEXT;
ALTER TABLE couples ADD COLUMN pet_name_proposal     TEXT;
ALTER TABLE couples ADD COLUMN pet_name_proposed_by  UUID REFERENCES users (id);
