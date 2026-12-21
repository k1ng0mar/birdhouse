# Games 18 and 19: Battleship and Guess Who

Build spec for Hermes. Umar asked for these two after reviewing his Offline Games screen recordings on 2026-12-16. The recordings show a same-device version. Birdhouse plays long distance, so both games here are async over the backend with sealed secrets, the same pattern as Daily Spark answers and quiz answers.

Designs live outside this repo, in `~/workspace/couples-app-design/games-18-19.html`, with screenshots in `~/workspace/couples-app-design/shots/games-18-19-v1/`:

1. `01-battleship-deploy.png`
2. `02-battleship-battle.png`
3. `03-guess-who-pick.png`
4. `04-guess-who-board.png`
5. `05-guess-who-reveal.png`

Match those screens. Maya is cobalt, Leo is tangerine, names in the designs are demo data. Real names and colours come from the couple profile, the way the other boards do it.

## Rules that apply to both games

- Versus tiles in the Games grid. Subtitle on the Games page becomes "Nineteen games plus quizzes for two. Live, or take turns." Update the count comment near the tile list too.
- Standard game menu on both boards: How to play, Mute sounds, Recent turns, Pass turn, Resign match in red. The dots button is the 40px white rounded square with hairline border and three black dots, same as every other board. No send feedback item. Umar removed it on 2026-12-15 and it stays removed.
- No nav bar inside a game.
- Colour means person. Cobalt marks Maya's ships, picks and guesses. Tangerine marks Leo's. Always pair colour with a name or initial, never colour alone.
- Black and white interface, Nest tokens, Cabinet Grotesk headings, Switzer body. Citron stays streak only, keep it out of both games. Green is done and online states. Red is resign and errors.
- Secrets stay sealed on the server. A fleet layout and a secret pick never travel to the partner's phone before the reveal moment defined below. The client renders only what the server sends it. This matches the security audit rule for sealed answers: couple id comes from the session, sealed data is never serialised to the other client early.
- Async first. Both games must work when one partner is offline for hours. Push is a wake-up ping with type and opaque id only, content stays on the server, same as the rest of the app. Live presence is a bonus: if both are in the game, turns land over the existing WebSocket.
- Waiting states name who and what next. "Leo is placing his fleet too", "Your shot, Maya", "Leo is picking his person too". One opt-in nudge a day at most, same as the other waiting states.
- No test code. Umar's ruling from 2026-12-15: tests written by whoever wrote the code confirm bias, so Birdhouse has no test suite (the focused tests in test/ pin behaviour; see the root README). Verify by running the real thing against the real backend, the way the other boards were checked. The full reasoning is recorded in the commit history.
- Private project, no pricing, no paywall, no ads, no unlock banners.

## Shared state model

Both games sit on the existing games endpoints and couple isolation. Suggested shape, adapt names to what the server already uses:

```
match {
  id, couple_id, game: "battleship" | "guess_who",
  phase, turn_user_id, winner_user_id | null,
  created_at, updated_at, version
}
```

- `version` increments on every accepted move. Clients send the version they saw. A stale version gets a conflict response and the client refetches. This kills double-fire and double-question races when both phones are open.
- Every move is validated server-side against phase and turn. The client can pre-check for instant feedback, the server decides.
- Recent turns in the menu reads the move log. Keep a move log table per match: actor, move type, public payload, created_at. Public payload holds only what both sides may see. A shot coordinate is public once fired. A fleet layout is never in the log.
- Resign ends the match, winner is the other partner, phase becomes `finished`. Pass turn hands the turn over without a move and logs it. In Battleship pass turn is allowed and counts as a wasted shot. In Guess Who pass turn skips the question.
- Rematch creates a fresh match. The finished match stays readable for the reveal screen and recent turns.
- One active match per game per couple. Starting a game while a match is active opens that match. A finished match offers rematch.

## Battleship

### Rules

- Grid 10 by 10. Columns A to J left to right, rows 1 to 10 top to bottom. Coordinates in copy use letter then number, for example D4.
- Fleet of five ships, 17 squares total:
  - Carrier, length 5
  - Battleship, length 4
  - Cruiser, length 3
  - Submarine, length 3
  - Patrol boat, length 2
- Ships sit horizontal or vertical. No diagonals. Ships may touch each other, edges and corners included. Overlap is the only placement ban. Touching allowed keeps placement forgiving on a phone and matches the recording, where ships sit close.
- One shot per turn, hit or miss. A hit earns no extra shot. Alternating single shots keeps async play fair when one partner checks in more often.
- A ship sinks when every square of it has been hit. The shooter learns the ship name on sinking: "You sank Leo's Cruiser."
- First to sink all five enemy ships wins. The match ends on that shot. There is no equalising turn.

### Phases and turn flow

1. `deploy`: both partners place fleets at the same time, each on their own phone. Neither sees the other's grid, progress beyond a ready flag, or ship positions. The design shows the partner line "Leo is placing his fleet too", which flips to "Leo's fleet is ready" when he locks in.
2. When both fleets are locked, phase becomes `battle`. First shot goes to the partner who locked in second, so rushing deployment earns nothing. Tell both sides whose shot it is.
3. `battle`: turns alternate one shot at a time until a fleet is fully sunk, someone resigns, or a pass turn is used.
4. `finished`: reveal screen state. Both full fleets become visible to both sides, with every shot marked. Winner copy names the winner. Rematch and back to games buttons, same layout family as the Guess Who reveal.

### Deploy screen

Design: `01-battleship-deploy.png`.

- Ship tray across the top, one chip per ship with length pips. Selected ship chip uses the player's tint. Placed ships show full pips in the player's colour.
- Grid is a dark panel, cells `#2A2A30`, ships in the player's colour. Selected ship carries a white inset outline.
- Drag a ship to move it, tap a placed ship to rotate it around its first square. If rotation would leave the grid or overlap, nudge the ship back inside if a legal spot exists at the same anchor area, otherwise shake once and keep the old orientation. Keep the shake small.
- Dragging shows a live preview. Legal preview is the player's colour. Illegal preview is red tint with the ship held above the finger. Releasing on an illegal spot returns the ship to where it was.
- Shuffle button randomises the whole fleet with a legal layout. Shuffle is the recording's RANDOM button, renamed to fit Birdhouse copy.
- Fleet ready button locks the fleet. It stays disabled until all five ships are placed, with the hint line naming what is missing: "Place your Patrol boat." Locking asks for confirmation once, because a locked fleet cannot change: "Lock this fleet in? You cannot move ships after this."
- After locking, the screen becomes a waiting state: your grid read-only, partner line naming their state, and a note that the first shot goes to whoever locked in second.

### Battle screen

Design: `02-battleship-battle.png`.

- Score cards: your hits, partner hits, ships sunk as a pair, for example 1–0.
- Enemy waters grid on top, labelled with the partner's name. Unknown squares are dark cells. Misses are a grey cross. Hits are the partner's colour with a black diamond. A sunk ship turns black with a grey outline, matching the recording. The aimed square carries a white outline and crosshair ring.
- Tap an unknown square to aim, tap Fire in the turn banner to shoot. Aiming is free and repeatable. Firing is final. Tapping an already shot square does nothing and shows a small hint: "Already shot there."
- Your fleet mini grid bottom left, your ships in your colour, partner hits marked on them, partner misses as crosses.
- Fleets card bottom right: one pip row per partner, grouped by ship in fleet order. A pip fills with the owner's colour while that square is unhit, turns black when hit, and the whole ship's pips turn black on sinking. Last shot line under the pips: "Last shot: hit at D4. One more sinks that ship." Variants: miss, hit, sunk with ship name, pass.
- Turn banner at the bottom. Your turn shows your avatar, "Your shot" copy and the Fire button, disabled until a square is aimed. Partner turn shows their avatar and "Leo is aiming" or "Waiting on Leo", with the grid still readable and aiming disabled.
- Cannon moment from the recording, adapted: on firing, a shell arc travels from the bottom of the screen to the aimed square, a small smoke puff at launch, then the result lands. Hit gets a diamond pop and a short haptic. Sinking gets the ship blackening square by square with a deeper haptic. Keep the whole sequence under a second and skippable by tapping. Respect mute sounds from the menu and reduced motion settings: reduced motion swaps the arc for a fade on the target square.
- When the partner fires while you are in the game, their shot animates on your mini grid the same way, then the banner flips to your turn.

### Battleship state and sync

```
battleship_state {
  fleets: { user_id: [ { ship, x, y, dir } ] }   // server only, sealed
  ready: { user_id: bool }
  shots: [ { by, x, y, result: hit|miss, sunk_ship | null, at } ]
}
```

- `x` is column 0 to 9, `y` is row 0 to 9, `dir` is `h` or `v`, anchor is the leftmost or topmost square.
- What each client receives during deploy: own fleet, own ready flag, partner ready flag. Nothing else about the partner.
- What each client receives during battle: own fleet, all shots by both sides with results, sunk ship names, turn, phase. The enemy fleet layout stays server-side. Sunk ship squares become public through the shot results themselves, which is fine, the shooter earned them.
- On `finished`, both fleets are sent to both clients for the reveal.
- Server validates placement: exactly the five ships, each length matches its ship, every square inside the grid, no overlaps. Invalid fleet gets a plain error and nothing is stored.
- Server validates shots: phase is battle, it is the shooter's turn, square inside the grid, square not already shot by that shooter. Result and sinking are computed server-side from the sealed fleet.
- Edge cases: both lock in at the same moment, second lock triggers battle start once, guarded by phase check. A shot sent twice by a retrying client returns the stored result for that version instead of firing again. App killed mid-deploy keeps the draft fleet locally and restores it on return, draft never syncs until locked. Partner never deploys: match sits in deploy with waiting copy, resign still available from the menu.

## Guess Who

### Rules

- Thirty characters, same set for both partners, listed in the trait table below. Each partner secretly picks one character. Both may pick the same character, that is legal and the reveal handles it.
- On your turn you either ask one question or make a guess.
- Questions come from the category chips: Gender, Eye colour, Hair, Hair colour, Skin tone, Glasses, Headwear, Facial hair, Earrings. Tapping a chip opens the values for that category. Picking a value asks the question, for example "Does Leo's person have blue eyes?" The server answers yes or no against the sealed pick, instantly, no partner input needed. That auto-answer is the recording's core mechanic and it suits async play.
- After the answer, the asker taps cards to eliminate candidates on their own board. Elimination is personal bookkeeping. Your board shows your eliminations, the partner's board shows theirs, and the counts are public: score cards show candidates left per side.
- Eliminating is free, reversible and untimed. Tap again to restore a card. Undo button restores the last elimination change. The turn ends when the asker taps Pass, or when they guess. Asking a question does not end the turn by itself, the elimination step belongs to the same turn.
- A guess names one character. Correct guess wins at once. Wrong guess loses at once, the partner wins without needing a turn. The recording ends exactly this way, a wrong guess on Jack against a secret David. Guess needs a confirmation sheet naming the character: "Guess Nia? Wrong ends the game."
- No question limit. The questions counter on the score card counts questions asked by both sides, for the reveal copy.

### Phases and turn flow

1. `pick`: both partners choose in secret at the same time. Partner line shows picking or locked state only.
2. Both locked moves to `play`. First turn goes to the partner who locked in second, same fairness rule as Battleship.
3. `play`: ask, eliminate, pass. Or guess and end it.
4. `finished`: reveal screen. Both picks shown side by side with who guessed what, winner copy, questions asked, candidates eliminated. Rematch and back to games.

### Pick screen

Design: `03-guess-who-pick.png`.

- Thirty faces in a five column grid, name under each face. Selected card gets a cobalt outline and tint, or tangerine when Leo is the viewer. Selection colour always follows the viewer.
- Surprise me picks a random character and selects it, still changeable before locking.
- Lock button names the pick: "Lock in Nia". Disabled with no selection, hint line explains the pick stays hidden until the reveal.
- Locking is final for the match, confirmation sheet once.

### Board screen

Design: `04-guess-who-board.png`.

- Score cards: your candidates left, partner candidates left, questions asked.
- Face grid five columns. Eliminated cards fade to grey at low opacity, name still readable. Your secret pick is marked only on your board, with a small dot in your colour on the card corner, so you can check your own pick at a glance. The partner never sees that mark.
- Category chips under the grid, wrapping. The active category chip is black. Tapping a chip opens a value sheet for that category, values as large tap targets with the question wording previewed: "Does Leo's person wear glasses?" Values already asked this match show their answer in the sheet, yes or no, and asking again is blocked with the answer shown instead. Repeat questions waste a turn in the recording, blocking them is kinder and costs nothing.
- Turn banner carries the last answer: "Leo's person has blue eyes? No." plus the Guess button on your turn. Guess opens a picker state: grid cards become guess targets, banner asks "Who is Leo's person?" with a cancel. Tapping a card opens the confirmation sheet.
- Partner turn: chips and guess disabled, banner names the partner and shows their last question and answer once it lands. Your eliminations stay editable on either turn, bookkeeping never blocks on turn order. Undo sits next to the banner.
- Answer moment: yes answers land in green text, no answers in red text, matching the recording's Yes and No treatment, with the question restated. Keep colour paired with the word, never colour alone.

### Reveal screen

Design: `05-guess-who-reveal.png`.

- Two cards side by side. Left card is the guess, tinted with the guesser's colour, labelled "You guessed" or the partner equivalent from the viewer's side. Right card is the actual pick, tinted with the picker's colour, labelled with their name.
- Headline names the outcome in plain copy: "Leo keeps his secret." for a wrong guess, "You found Tariq." for a correct one, mirrored for the other viewer.
- Sub line: questions asked and faces eliminated, for example "Nine questions, twenty two faces down."
- Both picks are revealed even when the guess was wrong, and even when both picked the same character. In that case the headline acknowledges it: "You both picked Nia."
- Rematch and back to games buttons.

### Faces

Original simple vector faces in the Birdhouse palette, drawn from trait data with a custom painter or layered SVG style shapes, the way Pip is built. No copied artwork from the recording. The design file shows the target look: round face, skin tone fill, hair shape and colour, eye colour dots, glasses, headwear cap, moustache or beard, earrings as citron dots, shirt in cobalt, tangerine, black or grey rotating by character index. Shirt colour carries no trait meaning, keep it out of the question set so nobody asks about it.

Trait values and how they draw:

- Skin tone: light `#F2C9A4`, medium `#C98A5B`, dark `#8A5632`, deep `#5C3A21`.
- Hair style: long (hair panel behind the face), short (cap of hair on top), curly (cluster of circles), bun (top cap plus bun circle), bald (nothing).
- Hair colour: black `#161619`, brown `#6B4226`, blond `#E8C766`, grey `#C4C4CA`, red `#C4502B`. Bald characters still carry a hair colour value in the table for facial hair drawing. Hair colour questions about a bald pick answer by the table value, which would mislead, so the server treats hair colour as matching only when hair style is not bald. Same guard for hair style questions: bald is its own value and answers cleanly.
- Eyes: blue `#2F55F5`, green `#14995A`, brown `#6B4226`, black `#161619`, drawn as coloured dots on white.
- Glasses: black round frames. Headwear: cap in shirt-rotation colour. Facial hair: moustache or beard in hair colour. Earrings: citron dots at both ears. Citron appears here as jewellery only, tiny and literal, which keeps the streak colour rule intact in spirit. If Umar objects, swap earrings to white dots.

Question wording per category, partner name substituted:

- Gender: "Is Leo's person female?" and the male variant.
- Eye colour: "Does Leo's person have blue eyes?"
- Hair: "Does Leo's person have long hair?" with short, curly, bun and bald variants. Bald wording: "Is Leo's person bald?"
- Hair colour: "Does Leo's person have blond hair?"
- Skin tone: "Does Leo's person have dark skin?" Values light, medium, dark, deep. Wording for deep: "very dark skin".
- Glasses: "Does Leo's person wear glasses?"
- Headwear: "Does Leo's person wear a cap?"
- Facial hair: "Does Leo's person have a moustache?" and beard variant. None is not askable, the two positive values cover it.
- Earrings: "Does Leo's person wear earrings?"

### Character trait table

Thirty characters, sixteen female and fourteen male, names chosen to travel across both cultures. This table is the source of truth for server data and face drawing. Seed it as data, the way quiz packs are seeded, so a future character set can ship without an app release.

| Name | Gender | Skin tone | Hair | Hair colour | Eyes | Glasses | Headwear | Facial hair | Earrings |
|---|---|---|---|---|---|---|---|---|---|
| Amara | female | deep | long | black | brown | no | no | none | yes |
| Ben | male | light | short | brown | blue | yes | no | none | no |
| Chidi | male | deep | short | black | black | no | no | beard | no |
| Dana | female | medium | bun | brown | green | no | no | none | yes |
| Elias | male | medium | curly | black | brown | no | no | moustache | no |
| Freya | female | light | long | blond | blue | no | no | none | no |
| Gus | male | light | bald | grey | green | yes | no | moustache | no |
| Hana | female | medium | long | black | black | yes | no | none | yes |
| Idris | male | dark | short | black | brown | no | yes | beard | no |
| June | female | light | short | grey | blue | yes | no | none | yes |
| Kofi | male | deep | curly | black | black | no | no | none | no |
| Lena | female | light | bun | red | green | no | no | none | yes |
| Mateo | male | medium | short | brown | brown | no | no | beard | no |
| Nia | female | dark | curly | black | brown | no | no | none | yes |
| Omar | male | medium | short | black | black | yes | no | moustache | no |
| Priya | female | dark | long | black | brown | no | no | none | yes |
| Quinn | female | light | short | red | green | yes | yes | none | no |
| Ravi | male | dark | short | black | black | yes | no | none | no |
| Sofia | female | medium | long | brown | brown | no | yes | none | yes |
| Tariq | male | medium | curly | brown | green | no | no | beard | no |
| Uma | female | dark | bun | black | black | yes | no | none | yes |
| Victor | male | light | short | grey | blue | no | no | moustache | no |
| Wren | female | light | curly | blond | blue | no | yes | none | no |
| Yusuf | male | dark | bald | black | brown | no | yes | beard | no |
| Zara | female | medium | long | brown | green | yes | no | none | yes |
| Alba | female | light | long | brown | brown | no | no | none | no |
| Bodhi | male | medium | bald | brown | black | yes | no | none | no |
| Cleo | female | dark | short | black | black | no | yes | none | yes |
| Dario | male | light | curly | brown | blue | no | no | none | no |
| Esme | female | medium | short | blond | green | yes | no | none | yes |

Distribution sanity, so questions stay useful: every category value matches between two and sixteen characters, most land between three and eleven. Gender splits close to even. Eye colour leans brown and black, blue and green stay minority. Glasses, headwear, facial hair and earrings are minority traits, good early questions. No two characters share the full trait set, every character is reachable by elimination.

### Guess Who state and sync

```
guess_who_state {
  picks: { user_id: character_id }              // server only, sealed
  locked: { user_id: bool }
  questions: [ { by, category, value, answer, at } ]
  eliminated: { user_id: [character_id] }
  guess: { by, character_id, correct } | null
}
```

- What each client receives during pick: own selection state, partner locked flag. The partner pick never leaves the server.
- What each client receives during play: own pick, both elimination lists and counts, question history with answers, turn, phase. The partner pick stays sealed. Elimination lists are public on purpose, watching the partner's board narrow is half the tension, and the recording shows candidate counts through play.
- Questions are answered server-side from the sealed pick and the trait table. The answer is stored in the question log so recent turns and repeat blocking read from one place.
- Eliminations sync as small state updates, debounced. They never affect turn order or validation, a client can eliminate offline and sync later, last write wins per user.
- Guess validation: phase is play, guesser's turn, character exists. Server compares against the sealed pick, sets winner, phase finished, then both picks become public for the reveal.
- Edge cases: guessing a character already eliminated on your own board is allowed, the confirmation sheet warns "You eliminated Nia earlier." Asking while the partner is mid-elimination is fine, turns are server-ordered. Both partners guessing in the same moment resolves by version check, first accepted guess ends the match, the second gets the finished state.

## Animation notes

- Battleship shot: shell arc plus smoke puff, under a second, tap to skip, reduced motion gets a fade. Hit diamond pops with a scale bounce. Sunk ship blackens square by square from the hit square outward.
- Guess Who elimination: card flips down to grey with a quick scale dip, restore flips back. Answer banner slides in. Reveal cards flip in sequence, guess first, pick second, headline last.
- Turn handover in both games: banner crossfades to the next partner with their avatar and colour. No full screen your-turn takeover, the recording has one and it would grate in async play.
- Sounds follow the existing game sound set and the mute toggle in the menu. Haptics on hit, sunk, correct guess and wrong guess only.

## Build order suggestion

1. Server match state, phases and validation for both games, reusing the existing games endpoints and couple isolation.
2. Battleship board, deploy then battle, local pass-and-play fallback matching the other boards while sync lands.
3. Guess Who faces from trait data, pick, board, question sheets, reveal.
4. Games grid tiles, subtitle count to nineteen, waiting cards on the Games page for active matches, push wake-ups for turn changes.
5. Verify by running real matches end to end on the real backend: deploy, battle to a sinking, pick, questions, wrong guess reveal, resign, rematch. No test code, per the ruling above.
