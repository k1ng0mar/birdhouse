-- Seed content. Rule (Umar, 2026-12-15): every question must be answerable
-- by both partners without having lived the other's life. Culture is a
-- subject to teach each other, never a prerequisite for answering.
-- Grow toward 40+ packs by adding migrations like this one; bump version
-- when a pack changes so clients refresh their cache.

INSERT INTO content_packs (id, title, version, sort, questions) VALUES
('everyday-us', 'Everyday us', 1, 10, '[
  {"prompt":"Your ideal start to a slow morning?","options":["Still in bed, talking","A walk outside","Breakfast together, no rush","Music on, getting things done"]},
  {"prompt":"When the day has been a lot, you recharge by...","options":["Quiet time alone","Talking it through","Moving my body","Something funny to watch"]},
  {"prompt":"Pick a small luxury.","options":["A long shower","A really good drink, hot or cold","Fresh sheets","An hour with no phone"]},
  {"prompt":"Your phone battery is at 5%. You...","options":["Text my person first","Save it, no drama","Find a charger immediately","Enjoy being unreachable"]},
  {"prompt":"A perfect evening at home includes...","options":["Cooking something together","A film we both pick","Games, slightly competitive","Talking until late"]}
]'::jsonb),
('taste-of-home', 'Taste of home', 1, 20, '[
  {"prompt":"Sweet or savoury when you snack?","options":["Sweet, always","Savoury, always","Depends on the hour","Whatever you are having"]},
  {"prompt":"Breakfast is...","options":["The best meal, sit down for it","Quick and simple","Whenever I first get hungry","Coffee or tea first, food later"]},
  {"prompt":"In the kitchen together, you are...","options":["Head cook","Happy assistant","In charge of music and tasting","Washing up crew"]},
  {"prompt":"A meal you want us to learn to make together?","options":["Something from my childhood","Something from yours","Something neither of us knows","Dessert. Always dessert"]},
  {"prompt":"Spice level, honestly?","options":["Bring the heat","A little warmth","Mild and proud","I will try yours once"]}
]'::jsonb),
('teach-me-yours', 'Teach me yours', 1, 30, '[
  {"prompt":"A celebration from your childhood you want to share with me is...","options":["A family gathering with lots of food","A religious festival","A birthday tradition","A seasonal or school event"]},
  {"prompt":"A word or phrase from home you want me to learn first?","options":["A greeting","Something affectionate","Something funny","A word with no translation"]},
  {"prompt":"Something people where you grew up just do, that outsiders find surprising?","options":["How we greet people","How we eat together","How we celebrate","How we show respect to elders"]},
  {"prompt":"A place from your life you want to walk me through one day?","options":["Where I grew up","My school or university","A market or busy street","Somewhere quiet in nature"]},
  {"prompt":"When you visit my home for the first time, you most want to...","options":["Meet the people who matter","Taste the food everyone talks about","See the places from my stories","Just live a normal day with me"]}
]'::jsonb),
('us-in-the-future', 'Us, in the future', 1, 40, '[
  {"prompt":"Our first home together should feel...","options":["Calm and uncluttered","Warm and full of our things","Bright, plants everywhere","Small but ours"]},
  {"prompt":"A skill you want us to learn together?","options":["A language","Cooking properly","Dancing, badly at first","Something with our hands"]},
  {"prompt":"Ten years from now, a good ordinary Tuesday looks like...","options":["Work we care about, home together","Slow mornings, no rushing","Family and friends close by","Still exploring, still curious"]},
  {"prompt":"Money, honestly: you are more...","options":["Save first, then relax","Spend on experiences","Careful with big things, loose with small","Let us make a plan together"]},
  {"prompt":"A trip we take when we finally can?","options":["Somewhere neither of us has been","Your home, properly","My home, properly","A road trip with no fixed plan"]}
]'::jsonb),
('how-we-talk', 'How we talk', 1, 50, '[
  {"prompt":"When something is wrong, you would rather I...","options":["Ask directly","Give you a little space first","Sit with you, no fixing","Make you laugh, then talk"]},
  {"prompt":"You feel most loved when I...","options":["Say it plainly","Show up in small ways","Make time, even when busy","Remember the little things"]},
  {"prompt":"A disagreement between us should end with...","options":["Talking it fully through","A pause, then talking","An apology and a hug","Laughing at ourselves"]},
  {"prompt":"Good news: who hears it first?","options":["You, immediately","Family","I sit with it a while","Everyone, all at once"]},
  {"prompt":"On a hard day, a message from me that helps most is...","options":["I am here, no rush","Tell me everything","A voice note","Something silly to break the mood"]}
]'::jsonb),
('would-you-rather', 'Would you rather', 1, 60, '[
  {"prompt":"Would you rather...","options":["Always be 10 minutes early","Always be exactly on time"]},
  {"prompt":"Would you rather...","options":["Live by the sea","Live in the mountains"]},
  {"prompt":"Would you rather...","options":["Know every language","Play every instrument"]},
  {"prompt":"Would you rather...","options":["A house full of guests","A quiet house, just us"]},
  {"prompt":"Would you rather...","options":["Sunrise person for life","Sunset person for life"]}
]'::jsonb)
ON CONFLICT (id) DO NOTHING;

INSERT INTO sparks (id, prompt, version, sort) VALUES
('spark-01','What is one small thing that made you smile today?',1,1),
('spark-02','What is something you want me to understand better about your day-to-day life?',1,2),
('spark-03','Describe your perfect ordinary day, from waking up to sleep.',1,3),
('spark-04','What is a song that feels like home to you, and why?',1,4),
('spark-05','What is something you are quietly proud of lately?',1,5),
('spark-06','If we had one free afternoon together this week, what would we do?',1,6),
('spark-07','What is a food from your childhood you want me to taste one day? Describe it.',1,7),
('spark-08','What does rest actually look like for you?',1,8),
('spark-09','Tell me about a place that shaped you.',1,9),
('spark-10','What is one thing you are looking forward to, big or small?',1,10),
('spark-11','What is a word in a language you speak that you wish everyone knew?',1,11),
('spark-12','When do you feel most like yourself?',1,12),
('spark-13','What is something kind someone did for you that you still remember?',1,13),
('spark-14','What would our home smell like, sound like, feel like?',1,14),
('spark-15','What is a question you wish people asked you more often?',1,15),
('spark-16','Describe a celebration you love, the way it actually happens.',1,16),
('spark-17','What is one habit of mine you have noticed and liked?',1,17),
('spark-18','If money and distance were no problem this month, what would we do first?',1,18),
('spark-19','What is something you are learning right now, or want to learn?',1,19),
('spark-20','What does a good apology look like to you?',1,20),
('spark-21','Tell me about the weather where you are, and what it makes you want to do.',1,21),
('spark-22','What is a story from your family that gets told again and again?',1,22),
('spark-23','What is one thing about growing up where you did that you are grateful for?',1,23),
('spark-24','How do you like to be comforted when you are sad?',1,24),
('spark-25','What is a small dream you have not said out loud much?',1,25),
('spark-26','Describe the best meal you have had this year.',1,26),
('spark-27','What is something you want us to be really good at as a couple?',1,27),
('spark-28','What made you laugh recently?',1,28),
('spark-29','If you could show me one view from your life right now, what would it be?',1,29),
('spark-30','What is one thing you want to thank the other person for this week?',1,30)
ON CONFLICT (id) DO NOTHING;
