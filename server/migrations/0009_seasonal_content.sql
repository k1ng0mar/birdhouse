-- Seasonal content (spec 13): three holiday quiz packs and eight
-- winter Daily Sparks. Same rules as 0002 and 0003 (see the date on
-- 2026-12-15): every question must be answerable by both partners
-- without having lived the other's life. Culture is a subject to
-- teach each other, never a prerequisite for answering. No question
-- assumes a food, place, or reference only one partner has lived.
-- Each pack keeps a "nothing special" style option, so a partner who
-- does not celebrate the holiday still has an answer that is theirs.
--
-- Pack ids are plain slugs; sorts 430, 440 and 450 continue the
-- ten-step order after rank-it-weekends at 420.
--
-- The Sparks go in with active = false on purpose. Today's Spark is
-- picked by days since 0001-01-01 modulo the number of active sparks
-- (handlers.rs, todays_spark), so one new active row would remap
-- every future day and swap the question under an answer someone
-- already gave today. Dormant rows leave the 365-day rotation exactly
-- as it is. Showing them in season needs a code change that swaps the
-- seasonal set in and out, not a migration.
--
-- Packs have no such constraint: /v1/quizzes lists every active pack,
-- so these three appear year round and are seasonal by theme only.
-- Date gating them would also be a code change.

INSERT INTO content_packs (id, title, version, sort, questions) VALUES
('winter-holidays', 'Winter holidays', 1, 430, '[
  {"prompt":"The darkest month of the year, your honest mood is...","options":["Low, I miss the daylight","Fine, I like the cold","Busy, the season fills up","Cosy, my indoor season"]},
  {"prompt":"A cold evening at home is best spent...","options":["Under a blanket with something warm","Out walking, wrapped up","Friends over, loud and warm","Getting an early night"]},
  {"prompt":"The first sign of winter you notice is...","options":["The days getting shorter","The first real cold","The heating going on","Rich food and treats appearing"]},
  {"prompt":"A winter celebration from growing up, yours looked like...","options":["A religious or holy day","A family gathering with special food","A school or community event","Nothing big, an ordinary month"]},
  {"prompt":"Would you rather...","options":["A white, snowy winter","A warm winter with no cold days"]}
]'::jsonb),
('new-year', 'New Year', 1, 440, '[
  {"prompt":"New Year''s Eve, your ideal version is...","options":["A big night out with people","A quiet night, just us","Family gathering, food and games","Asleep before midnight"]},
  {"prompt":"A resolution you would actually keep is...","options":["Move a little more","Read more, phone less","Call people more often","Nothing, I do not do resolutions"]},
  {"prompt":"The year that just ended was mostly...","options":["A year of change","Steady, same as always","Hard in places, good in others","Fast, I cannot believe it is over"]},
  {"prompt":"When the clock hits midnight, you feel...","options":["Hopeful, a fresh start","Nothing special","Tired, honestly","Grateful for the year gone"]},
  {"prompt":"A new year is a good moment to change a habit.","options":["Strongly agree","Mostly agree","Mostly disagree","Strongly disagree"]}
]'::jsonb),
('valentines-day', 'Valentine''s Day', 1, 450, '[
  {"prompt":"Valentine''s Day, your honest take is...","options":["Love it, mark the day","Nice, not a big deal","Overrated, just a date","Only if we make it ours"]},
  {"prompt":"The right Valentine''s gift is...","options":["Something made by hand","A night out together","Flowers or the traditional thing","Words, said properly"]},
  {"prompt":"Romance in a relationship shows up most in...","options":["Small daily things","Big occasional gestures","Time given, undivided","Words spoken often"]},
  {"prompt":"A day that celebrates us should be...","options":["A proper date, planned","An ordinary day with a small gift","Something neither of us usually does","Cooking together at home"]},
  {"prompt":"Would you rather...","options":["Get a thoughtful handmade gift","Get exactly the thing I asked for"]}
]'::jsonb)
ON CONFLICT (id) DO NOTHING;

-- active = false: see the header. sort 366-373 continue the numbering
-- after spark-365, in case a later code change activates these.
INSERT INTO sparks (id, prompt, version, sort, active) VALUES
('spark-winter-01','What is the best thing about this time of year, where you are?',1,366,false),
('spark-winter-02','Describe the light where you are today: when it rises and when it sets.',1,367,false),
('spark-winter-03','What food or drink signals the cold season for you?',1,368,false),
('spark-winter-04','Tell me about a cold night you remember warmly.',1,369,false),
('spark-winter-05','How does your street look on the darkest day of the year?',1,370,false),
('spark-winter-06','What is one thing you want us to do together this winter?',1,371,false),
('spark-winter-07','Describe a celebration from this season as you actually spend it.',1,372,false),
('spark-winter-08','What are you hoping the new year brings for us?',1,373,false)
ON CONFLICT (id) DO NOTHING;
