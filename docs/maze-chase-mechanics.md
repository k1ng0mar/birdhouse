# Game 20: Maze Chase

Build spec for Hermes. Umar's design, 2026-12-16. Asymmetric Pac-Man style chase for two phones, live over the backend. One player controls two ghost chasers with both thumbs. The other controls a single runner. The runner collects orbs to unlock the exit and escape, or survives until the timer ends. The chasers win by contact.

Designs live outside this repo, in `~/workspace/couples-app-design/maze-chase.html`, with screenshots in `~/workspace/couples-app-design/shots/maze-chase-v7/`:

1. `01-chaser-landscape.png`
2. `02-runner-landscape.png`
3. `03-power-cherry-landscape.png`
4. `04-capture-landscape.png`
5. `05-result-landscape.png`

Match those screens. Maya and Leo in the designs are demo data. Real names and colours come from the couple profile, the way the other boards do it. Characters carry no white border or outline. Umar ruled that on 2026-12-16, it applies to the runner, both ghosts, and every state they appear in, including the result screen.

## Standing rules

- Versus tile in the Games grid. Maze Chase is game 20, after Battleship and Guess Who at 18 and 19. When all three land, the Games subtitle reads "Twenty games plus quizzes for two. Live, or take turns." Update the count comment near the tile list too.
- Fullscreen landscape. Entering Maze Chase rotates to landscape and hides system bars. Leaving restores portrait and the tab bar. This is the only game that does this, Umar asked for proper space.
- No nav bar inside the game. Standard game menu: How to play, Mute sounds, Recent turns, Resign match in red. Pass turn does not apply, the game is live. The dots button is the 40px white rounded square with hairline border and three black dots, same as every other board. No send feedback item. Umar removed it on 2026-12-15 and it stays removed.
- Colour means person, with two named exceptions in this game. The runner is citron and the ghosts are the chaser player's colour in two shades, tangerine and deep tangerine in the design, so the two ghosts separate at a glance. During Power Cherry mode both ghosts turn cobalt with scared faces. Name labels sit above every character at all times, never colour alone.
- Black and white interface, Nest tokens, Cabinet Grotesk headings, Switzer body. The maze board is dark, walls chunky cobalt with lighter tops, orbs glowing citron, exit door grey while locked and green when open. Cherry red is `#E5484D`, used for the cherry, the power timer bar, and the respawn marker. Green is exit open and done states. Red elsewhere stays resign and errors.
- Private project, no pricing, no paywall, no ads, no economy rewards. Umar's plan mentioned participation rewards, that does not apply here. Pip treats at most, and only if Pip already has a treat system by then.
- No test code. Umar's ruling from 2026-12-15: tests written by whoever wrote the code confirm bias, so Birdhouse carries none. Verify by running the real thing on two devices against the real backend. The full reasoning is in `server/HANDOVER.md`.

## Core rules

| Thing | Value |
| --- | --- |
| Chasers | One player, two ghost characters, controlled independently |
| Runner | One player, one character |
| Round duration | 120 seconds |
| Orbs on the map | 20 |
| Orbs to unlock the exit | 14 |
| Rounds per match | Two minimum, roles swap after round one |

- Chasers win by capturing the runner before the exit escape and before the timer ends.
- Runner wins two ways. Collect 14 orbs, the exit unlocks, reach the exit and escape. Or survive until the timer reaches zero, orbs or no orbs.
- Unlocking the exit does not win the round by itself. The runner still has to reach it, and can still be caught on the way.
- The exit is visible from the start, grey and locked, and turns green with an arrow the moment the fourteenth orb lands.
- Either ghost can capture. Both ghosts never need to touch the runner at once.
- Each character is an independent entity with its own position, direction, speed state and ability state. Treat them that way in movement, collision, animation and networking. Do not build a combined two-character controller.

## Controls

Swipe controls, no joysticks. Umar ruled joysticks out on 2026-12-16.

- Chaser player: a swipe that starts on the left half steers ghost one. A swipe that starts on the right half steers ghost two. Both thumbs work at the same time, each swipe is tracked by pointer id so the halves never steal each other's input. No zone hint icons or divider on the game screen, Umar ruled those out on 2026-12-16. Teach the halves in How to play and the pre-round countdown, then keep the maze clean. A small double tap ability hint is the only control hint allowed in game.
- Runner player: a swipe anywhere steers the runner.
- A swipe sets a wanted direction, up, down, left or right. The character turns at the next valid grid intersection where that direction is open. Until then it keeps moving in its current direction. This is the Pac-Man cornering feel, queue the turn early and it happens at the corner.
- Double tap triggers the special ability. Runner double tap is Dash. Chaser double tap is Surge: double tap on the left half surges ghost one, double tap on the right half surges ghost two. Double tap must not fight swipe detection: a swipe is a drag past a small threshold, a double tap is two short taps inside 300ms with little movement. Tune on a real device, this is feel work.
- Input sends wanted direction changes and ability triggers to the server. The client never sends positions.

## Movement

- Grid based. Characters move between connected grid cells, four directions, no diagonals, no passing through walls.
- Speed is measured in cells per second. Starting values in the balance section below.
- A character continues in its current direction until blocked by a wall or redirected by a queued turn. Blocked means stopped at the cell centre, facing the wall, until a valid direction arrives.
- Reversing direction is allowed at any point, not only at intersections. Running away needs it.
- Dash raises speed only. It never lets a character skip cells or pass through walls.
- The client predicts its own characters' movement for responsiveness and reconciles against server snapshots. Partner characters interpolate between snapshots. Prediction rules are in the networking section.

## Capture

Contact starts a capture sequence, the round does not end on the same frame as the touch.

1. A ghost and the runner occupy the same cell, or cross through each other between cells, on the server's authoritative positions.
2. The server validates the contact, including the latency grace below.
3. The runner enters a captured state. Both clients play the capture moment from `04-capture-landscape.png`: caught banner, the ghost that got her named, 0.8 to 1.2 seconds.
4. The round ends, chasers take the round, result screen shows capture time and orbs banked.

Rules:

- Once capture begins the outcome cannot reverse. Dash, Surge, cherry and exit all stop mattering.
- Duplicate contact events produce one result. The server moves the round out of the playing phase on first validated contact and ignores the rest.
- Capture is disabled against a vulnerable ghost during Power Cherry mode. Contact then eats the ghost instead, see below.
- A stunned ghost at the centre respawn cannot capture and cannot be eaten again until the stun ends.

## Orbs and exit

- 20 orbs per map at fixed cells defined by the map. The runner collects an orb by entering its cell. Ghosts pass over orbs without collecting them.
- HUD shows orbs banked against 14, for example "11 / 14", plus time and exit state, locked or open.
- The fourteenth orb unlocks the exit on both screens at once, with a clear visual change and a short banner for the runner, "Exit open". The chasers see the door turn green too. No hidden information in this game, the whole maze is visible to both players at all times.
- Reaching the exit cell while unlocked ends the round, runner wins. Reaching it while locked does nothing, it is a normal floor cell.
- Orbs past 14 still collect and count on the result screen. They still feed the Dash charge meter, see Abilities.

## Abilities

Three abilities. Ship Dash and Surge first. Decoy follows once the core game is balanced.

| Character | Ability | Trigger | Effect |
| --- | --- | --- | --- |
| Runner | Dash | Double tap | Speed up for a short burst |
| Runner | Decoy | Later | False position marker |
| Chasers | Surge | Double tap that ghost's half | Speed burst for that ghost |

Starting values, all adjustable during testing:

- Dash is earned, Umar's ruling 2026-12-16. The runner starts each round with zero charges. Every 5 orbs collected earns one Dash charge, maximum 1 held. Double tap consumes the charge: plus 45 percent speed for 1.6 seconds. No cooldown timer. While a charge is held, orb progress toward the next charge pauses at full, orbs collected while holding do not bank toward the next charge. The meter bottom right on the runner screen shows orbs toward the next charge, for example "Dash 4/5" with the ring four fifths full, and a full citron ready state labelled "READY · DOUBLE TAP" when charged, as in the design. Double tap with no charge does nothing, no error shown.
- Surge is cooldown only, nothing earns it. Plus 40 percent speed for 2 seconds for the one ghost whose half was double tapped, left half for ghost one and right half for ghost two. Shared cooldown 12 seconds across both ghosts, so surging one locks the other out until it ends. The surging ghost shows a speed trail so the runner can read which ghost is fast. A ghost cannot surge while vulnerable in power mode or while stunned at the centre respawn. Surge stacking with the cherry speed boost is capped: combined speed never exceeds plus 50 percent over base, whichever boost ends first drops away and the other continues.
- Decoy, later: drops a false runner marker that lasts 3 seconds. Design it when it is built, do not guess now.
- Ability triggers are validated server-side: Dash against held charges, Surge against its cooldown. A trigger with no charge or inside cooldown is ignored, no error shown. Charge and cooldown state is server-owned and sent in snapshots so both screens agree after a reconnect.

## Power Cherry

The cherry is contested. Either side can eat it, and what happens depends on who gets there first. Umar's ruling, 2026-12-16.

- A cherry spawns at a fixed map point at 30 seconds into the round and again at 75 seconds. One cherry on the map at a time. If the first cherry is still uneaten at 75 seconds, it stays and no second one spawns. The spawn point is marked on the map definition per map, reachable by both sides, roughly fair distance from runner and ghost spawns. Draw it at orb scale, slightly larger than an orb only, Umar ruled the first design cherry too big.
- Both players see the cherry the moment it spawns, with a short banner, "Cherry is contested". No label sits on the maze itself.
- Whoever enters the cherry cell first eats it. The server decides ties by authoritative position and tick order. The loser sees the cherry vanish and a banner naming what happened.
- If a ghost eats it: that ghost alone gets a speed boost, plus 35 percent for 5 seconds, with a red trail or glow so the runner can read which ghost is fast. The other ghost is unchanged. Capture rules stay normal.
- If the runner eats it: power mode for 6 seconds. Both ghosts turn cobalt with scared faces and slow to 75 percent speed. Capture is disabled. The runner can eat a ghost by contact.
- An eaten ghost returns to the middle of the map, the centre respawn cell defined per map, and cannot move for 2.5 seconds. It shows a stun state, stars or a countdown ring, and its name label stays. After the stun it moves normally, in whatever state power mode is in by then. If power mode is still running it is vulnerable again. If power mode ended during the stun, it comes back dangerous.
- Eating both ghosts in one power mode is allowed and should feel great. Each eaten ghost respawns and stuns independently.
- The second ghost stays dangerous the moment power mode ends. Contact in the last frames of power mode eats the ghost. Contact after the timer bar empties captures the runner. The server's power mode end time decides, with the same latency grace as capture.
- HUD during power mode: cherry icon, "Power mode" label, seconds remaining to one decimal, and a draining bar, as in `03-power-cherry-landscape.png`. Both screens show it. The chaser screen also shows which ghost was eaten and its stun countdown.
- Power mode and a ghost speed boost never overlap, the cherry is eaten once. Dash during power mode is allowed and stacks with nothing, the runner's speed is her own.
- The cherry does not count as an orb and does not unlock anything.

## Maps

Three handcrafted maps. Hermes authors the grids, these specs say what each map must contain and how to check it.

- Classic: balanced corridors and intersections. The default map, round one and round two of a first match.
- Crossroads: more intersections, multiple escape routes. Favours the runner slightly, good second map.
- Deadlock: narrow passages, dead ends, choke points. Favours the chasers slightly, dead ends are where captures happen.

Map format: a grid of cells, 27 wide by 11 tall fits the landscape board in the designs, each cell wall or floor, authored as strings in server data so a map can change without an app release. The client receives the map at match start and renders chunky rounded wall blocks with lighter tops, as designed. Adjacent wall cells render as joined blocks with small gaps, matching the design's tiled look.

Every map defines:

- Two ghost spawn cells, apart from each other, one on each side of the map.
- One runner spawn cell.
- One exit cell, fixed, visible from the start.
- 20 orb cells.
- One cherry spawn cell.
- One centre respawn cell, middle of the map, where eaten ghosts return.
- Fair starting distances: shortest path from each ghost spawn to the runner spawn at least 8 cells, and the two ghosts should not both reach the runner's first orb before she can. Check with pathfinding when authoring, then play it.
- No inaccessible floor cells. Every floor cell reachable from every spawn. No orb, cherry or exit cell sealed off.
- At least two distinct routes between the runner spawn and the exit, so one ghost cannot camp the only door. Ghosts may camp the exit area, that is tactics, but the runner needs a second way in.
- The centre respawn cell must not sit on the only route to the exit. A stunned ghost there should not body-block the runner's escape. Characters do not collide with each other except capture and eating, so this is about fairness of position after stun, not blocking.

Map choice: the match creator picks the map, default Classic. Both rounds of a match use the same map, roles swap on it. Rematch can pick a new map.

## Match flow

1. Match created from the Games tile. Creator picks map. Partner gets a push wake-up, type and opaque id only.
2. Roles assigned. Round one: creator runs or chases, pick at creation, default creator chases. Round two swaps, always. Each player plays both roles in a match.
3. Both players in the game, ready check, preparation countdown 3 seconds, characters at spawns, controls locked until go.
4. Round plays: capture, escape, or timer expiry ends it.
5. Capture sequence if caught, then round result: winner, capture or escape time, orbs banked, cherries eaten by each side, ghosts eaten.
6. Round two, roles swapped, same map, fresh orbs and timer.
7. Match result. Two rounds can split one each. Tiebreak by total orbs banked as runner, then by fastest capture, then declare a draw and offer rematch. A draw is a fine result for a couples game, do not force a sudden death round unless Umar asks.
8. Rematch creates a fresh match. The finished match stays readable for recent turns.

If a player never joins, the match waits in a lobby state with a waiting message naming who, same pattern as the other games. A live round cannot start with one player. There is no bot.

## Networking and server authority

This is a live game, the second one depending on real-time feel after Table Tennis. Kaduna to Belgium latency is the design constraint, plan for 120 to 250ms round trip and make it feel fine there.

- Server authoritative. The server owns character positions, movement and speed, wall collision, orb collection, cherry spawn and eating, power mode timing, capture, exit unlocking, round timer, and match outcome. The client cannot declare any of these.
- Server tick: fixed simulation step, 20 ticks per second is a sane start. Clients send input events, wanted direction per character and ability triggers, timestamped with a client sequence number. The server applies inputs at tick boundaries.
- Snapshots: server broadcasts state at tick rate or every second tick, positions as cell plus fraction, directions, speeds, orb set, cherry state, power mode end time, cooldowns, stun timers, round clock. Snapshots carry a tick number so clients can drop stale ones.
- Prediction: each client predicts its own characters immediately on swipe, using the same grid movement rules, and reconciles when snapshots land. Correction should be a small glide, never a teleport, unless the error is large. Partner characters interpolate between the last two snapshots, rendering slightly behind server time for smoothness.
- Capture latency grace: contact is checked on server positions, but a capture only counts if the ghost and runner were within contact distance for two consecutive ticks, or crossed cells in the same tick. This stops a runner dying to a ghost she had already dodged on her screen because her turn input was still in flight. Tune the window on real devices between Kaduna and Belgium before calling it done. The same grace applies in reverse for eating a ghost and for the cherry tie.
- Input validation: direction must be one of four, ability must be off cooldown, character must belong to the sender's role. Anything else is ignored and logged server-side. Rate limit input events per connection so a stuck client cannot flood the tick.
- Couple isolation as everywhere: couple id from the session, a match is only visible to its two players, sealed data rules do not apply here because nothing is secret, but state still only travels to the couple.
- Reconnection: a dropped player rejoins the same match and round. The server keeps simulating. If the runner disconnects, her character stops at the next wall and ghosts can still capture her, so agree a pause rule with Umar before shipping: suggested, round pauses for up to 20 seconds on disconnect, once per round per player, then play resumes with the character idle. Show "Reconnecting" on both screens. A player who leaves through the menu resigns the match.
- Push is wake-up only, type and opaque id, content stays on the server. Push invites the partner to a lobby. It never carries game state.

## State model

Suggested shape, adapt names to what the server already uses:

```
match {
  id, couple_id, game: "maze_chase", map_id,
  phase: lobby | countdown | playing | capture | round_result | finished,
  round: 1 | 2, runner_user_id, chaser_user_id,
  round_wins: { user_id: count }, winner_user_id | null,
  created_at, updated_at, version
}

round_state {            // server memory during play, snapshot to clients
  tick, clock_ms_left,
  characters: [
    { id: "runner" | "ghost1" | "ghost2", cell, frac, dir, wanted_dir,
      speed_cells_per_sec, state: normal | dashing | boosted |
      vulnerable | stunned | captured, state_ends_at_tick }
  ],
  orbs_left: [cell], orbs_banked,
  exit_unlocked: bool,
  cherry: { state: waiting | spawned | eaten, cell, spawn_at_ms },
  power_mode_ends_at_tick | null,
  dash: { charges_held: 0 | 1, orbs_toward_charge: 0..4 },
  surge_ready_at_tick,
  surge: { ghost_index, until_tick } | null
}
```

- `version` increments on phase changes and round results, the persistent events. Tick snapshots use tick numbers instead, do not write every tick to the database.
- Persist match, round results, and a move log of public events: orb milestones, cherry spawned and eaten by whom, ghost eaten, capture, escape, resign. Recent turns in the menu reads that log. Raw inputs are not logged.
- One active Maze Chase match per couple. Opening the tile while a match is live rejoins it. A finished match offers rematch.

## Balance starting values

All values are starting points for testing on real devices, not final. The runner has two win paths and the chasers have one, and two ghosts controlled by one brain react slower than one runner. Expect the chasers to need their speed edge.

| Setting | Starting value |
| --- | --- |
| Round timer | 120 seconds |
| Orbs total / to unlock | 20 / 14 |
| Runner speed | 5.2 cells per second |
| Ghost speed | 5.5 cells per second |
| Vulnerable ghost speed | 75 percent of ghost speed |
| Dash | plus 45 percent, 1.6 seconds, earned: 1 charge per 5 orbs, max 1 held, starts at zero, no cooldown |
| Surge | Plus 40 percent speed for 2 seconds, one ghost, 12 second shared cooldown, cooldown only, not earned |
| Cherry spawns | 30s and 75s into the round |
| Ghost cherry boost | plus 35 percent, 5 seconds, that ghost only |
| Power mode | 6 seconds |
| Eaten ghost stun | 2.5 seconds at centre respawn |
| Capture sequence | 0.8 to 1.2 seconds |

Tuning order if one side wins everything: ghost speed first in small steps, then cherry spawn times, then orb threshold. Change one value at a time and play both roles.

## Edge cases

- Runner collects the fourteenth orb and reaches the exit in the same tick a ghost makes contact. Server tick order decides, escape checked before capture if she entered the exit cell first in that tick. Log which happened, the result screen copy must match.
- Timer expires during the capture sequence. Capture already validated wins, the sequence finishes.
- Timer expires during power mode. Runner wins by survival, power mode just ends with the round.
- Cherry spawns while a character stands on the cherry cell. That character eats it immediately. Spawn points should avoid spawns and the exit so this stays rare and fair.
- Ghost eats the cherry while the other ghost is stunned. Boost applies to the eater only, stun unchanged.
- Runner eats the cherry while a ghost is mid-boost from an earlier cherry. Cannot happen, one cherry at a time and boosts come only from cherries, but if timings ever overlap, power mode cancels the boost.
- Both ghosts eaten, then power mode ends while both are stunned. They come back dangerous at the centre. The runner had her window, that is the game.
- Swipe on the divider line itself. The half is decided by where the swipe starts. Exactly on the line counts as left half.
- Double tap during countdown, capture, or result. Ignored.
- Runner collects her fifth orb while already holding a Dash charge. No second charge banks and progress stays paused until she spends the held charge, then counting resumes from the next orb.
- Runner double taps Dash with zero charges. Ignored, meter unchanged.
- Dash charge carries across the cherry power mode and across a ghost stun, it only clears when spent or the round ends. Charges reset to zero each round, role swap included.
- App backgrounded mid-round. Treat as disconnect, pause rule applies.
- Rotation locked to landscape only inside Maze Chase. Exiting to Games, resigning, or match end restores portrait before the next screen renders, no sideways flash of the tab bar.

## Build order suggestion

1. Grid engine: map format, cell navigation, movement, wall collision, queued turns. Classic map only.
2. Local prototype: runner swipe, ghost dual swipe on one device for feel, orbs, exit, timer, capture. Tune cornering here, it decides whether the game feels right.
3. Server simulation: tick, inputs, snapshots, prediction and reconciliation, capture with latency grace.
4. Abilities: Dash earned from orbs, Surge per ghost half on cooldown.
5. Power Cherry: contested spawn, ghost boost, power mode, eating ghosts, centre respawn and stun.
6. Match flow: lobby, countdown, role swap, results, tiebreak, rematch, reconnection and pause rule.
7. Crossroads and Deadlock maps, balance passes on real devices, sound, polish.

Decoy waits until after balance. Do not build it into the first version.
