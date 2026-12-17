//! Game 20, Maze Chase (build spec 2026-12-16): one player runs a single
//! character, the other steers two ghosts, live across two phones.
//!
//! The server owns every fact that decides a round: positions, speed, wall
//! collision, orb pickups, the cherry, power mode, capture, the exit and the
//! clock. Phones send wanted directions and ability triggers only, never
//! positions, and they cannot declare any outcome.
//!
//! Nothing in this game is secret: the whole maze is visible to both players,
//! so snapshots are public and go to the couple's room. No economy award is
//! paid for a match here (build spec: game 20 has no rewards).
use crate::error::{ApiError, ApiResult};
use crate::house::GameCreateBody;
use crate::{AppState, AuthUser, WsEnvelope};
use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;
use uuid::Uuid;

pub const MAZE: &str = "maze_chase";

pub fn is_kind(kind: &str) -> bool {
    kind == MAZE
}

const COLS: usize = 27;
const ROWS: usize = 11;

// --- balance (starting values, build spec) ---
const ROUND_MS: i32 = 120_000;
const TICK_MS: u64 = 50; // 20 ticks per second
const SNAPSHOT_EVERY: u64 = 2; // 10 snapshots per second
const COUNTDOWN_MS: i32 = 3_000;
const RESULT_MS: i32 = 4_000;
const ORBS_TO_OPEN: u32 = 14;
const RUNNER_SPEED: f64 = 5.2;
const GHOST_SPEED: f64 = 5.5;
const VULNERABLE_MULT: f64 = 0.75;
const DASH_MULT: f64 = 0.45;
const DASH_MS: i32 = 1_600;
const SURGE_MULT: f64 = 0.40;
const SURGE_MS: i32 = 2_000;
const SURGE_CD_MS: i32 = 12_000;
const CHERRY_BOOST_MULT: f64 = 0.35;
const CHERRY_BOOST_MS: i32 = 5_000;
const POWER_MS: i32 = 6_000;
const STUN_MS: i32 = 2_500;
const BOOST_CAP: f64 = 0.50;
const CHERRY_AT_MS: [i32; 2] = [30_000, 75_000];
/// Two consecutive ticks in the same cell, or a cell crossing, before contact
/// counts. Half of the latency grace in the spec; tuned on real phones.
const CONTACT_TICKS: i32 = 2;
/// A player's heartbeat older than this pauses the round.
const BEAT_STALE_MS: u64 = 4_000;
const PAUSE_MS: i32 = 20_000;
/// Both phones gone this long: the engine stops and waits for a rejoin.
const ABANDON_MS: u64 = 120_000;

// ---------- maps ----------

/// A row is five units of five cells (25 interior cells), so a row's length
/// can only be wrong if a unit is. The border wall is wrapped around them,
/// giving the 27 by 11 board the designs show.
type Row = [&'static str; 5];

struct MapDef {
    id: &'static str,
    name: &'static str,
    rows: [Row; 9],
    /// Exactly twenty orb cells as (column, row) in board coordinates inside
    /// the border: countable here, and checked to be on the floor at boot.
    orbs: [(usize, usize); 20],
}

/// `#` wall, `.` floor, `G` ghost spawn, `R` runner spawn, `E` exit,
/// `C` cherry, `X` centre respawn.
///
/// Classic keeps even corridors and even wall blocks. Crossroads opens a gap
/// in every wall block, so every crossing is a way through. Deadlock leaves
/// only two gaps per wall row: one-wide chokes where captures happen, and no
/// outer lane, so running means committing.
const MAP_DEFS: [MapDef; 3] = [
    MapDef {
        id: "classic",
        name: "Classic",
        rows: [
            ["G....", ".....", ".....", ".....", ".G..."],
            ["##.##", "##.##", "##.##", "##.##", "##.##"],
            [".....", ".....", ".....", ".....", "....."],
            ["##.##", "##.##", "##.##", "##.##", "##.##"],
            [".....", "C....", "..X..", ".....", ".E..."],
            ["##.##", "##.##", "##.##", "##.##", "##.##"],
            [".....", ".....", ".....", ".....", "....."],
            ["##.##", "##.##", "##.##", "##.##", "##.##"],
            [".....", ".....", "..R..", ".....", "....."],
        ],
        orbs: [
            (4, 1),
            (9, 1),
            (14, 1),
            (19, 1),
            (2, 3),
            (7, 3),
            (12, 3),
            (17, 3),
            (22, 3),
            (3, 5),
            (9, 5),
            (17, 5),
            (4, 7),
            (9, 7),
            (14, 7),
            (19, 7),
            (3, 9),
            (8, 9),
            (17, 9),
            (22, 9),
        ],
    },
    MapDef {
        id: "crossroads",
        name: "Crossroads",
        rows: [
            ["G....", ".....", ".....", ".....", "....G"],
            ["#.#.#", "#.#.#", "#.#.#", "#.#.#", "#.#.#"],
            [".....", ".....", ".....", ".....", "....."],
            ["#.#.#", "#.#.#", "#.#.#", "#.#.#", "#.#.#"],
            [".....", "C....", "..X..", ".....", ".E..."],
            ["#.#.#", "#.#.#", "#.#.#", "#.#.#", "#.#.#"],
            [".....", ".....", ".....", ".....", "....."],
            ["#.#.#", "#.#.#", "#.#.#", "#.#.#", "#.#.#"],
            [".....", ".....", "..R..", ".....", "....."],
        ],
        orbs: [
            (3, 1),
            (8, 1),
            (13, 1),
            (18, 1),
            (23, 1),
            (2, 3),
            (6, 3),
            (10, 3),
            (14, 3),
            (18, 3),
            (22, 3),
            (3, 5),
            (17, 5),
            (4, 7),
            (9, 7),
            (14, 7),
            (19, 7),
            (3, 9),
            (8, 9),
            (18, 9),
        ],
    },
    MapDef {
        id: "deadlock",
        name: "Deadlock",
        rows: [
            [".....", "G....", ".....", ".....", "....G"],
            ["####.", "##.##", "####.", "##.##", "####."],
            [".....", ".....", ".....", ".....", "....."],
            ["####.", "##.##", "####.", "##.##", "####."],
            [".....", "C....", "..X..", ".....", ".E..."],
            ["####.", "##.##", "####.", "##.##", "####."],
            [".....", ".....", ".....", ".....", "....."],
            ["####.", "##.##", "####.", "##.##", "####."],
            [".....", ".....", "..R..", ".....", "....."],
        ],
        orbs: [
            (3, 1),
            (9, 1),
            (13, 1),
            (20, 1),
            (2, 3),
            (8, 3),
            (16, 3),
            (22, 3),
            (4, 5),
            (10, 5),
            (17, 5),
            (24, 5),
            (3, 7),
            (9, 7),
            (15, 7),
            (21, 7),
            (4, 9),
            (9, 9),
            (17, 9),
            (22, 9),
        ],
    },
];

pub struct BuiltMap {
    pub id: &'static str,
    pub name: &'static str,
    pub grid: Vec<String>,
    pub floor: Vec<bool>,
    pub orbs: Vec<usize>,
    pub ghosts: [usize; 2],
    pub runner: usize,
    pub exit: usize,
    pub cherry: usize,
    pub centre: usize,
}

impl BuiltMap {
    fn walkable(&self, cell: usize) -> bool {
        self.floor.get(cell).copied().unwrap_or(false)
    }
}

fn cell_at(col: usize, row: usize) -> usize {
    row * COLS + col
}

fn build_map(def: &MapDef) -> BuiltMap {
    let mut floor = vec![false; COLS * ROWS];
    let mut grid = Vec::with_capacity(ROWS);
    let mut ghosts: Vec<usize> = Vec::new();
    let mut runner = 0usize;
    let mut exit = 0usize;
    let mut cherry = 0usize;
    let mut centre = 0usize;
    // Border wall, nine interior rows, border wall.
    grid.push("#".repeat(COLS));
    for row in def.rows.iter() {
        let mut line = String::with_capacity(COLS);
        line.push('#');
        for unit in row.iter() {
            line.push_str(unit);
        }
        line.push('#');
        let y = grid.len();
        for (x, c) in line.chars().enumerate() {
            if c == '#' {
                continue;
            }
            let cell = cell_at(x, y);
            floor[cell] = true;
            match c {
                'G' => ghosts.push(cell),
                'R' => runner = cell,
                'E' => exit = cell,
                'C' => cherry = cell,
                'X' => centre = cell,
                _ => {}
            }
        }
        grid.push(line);
    }
    grid.push("#".repeat(COLS));
    let orbs: Vec<usize> = def
        .orbs
        .iter()
        .map(|(x, y)| cell_at(*x, *y))
        .filter(|c| floor.get(*c).copied().unwrap_or(false))
        .collect();
    BuiltMap {
        id: def.id,
        name: def.name,
        grid,
        floor,
        orbs,
        ghosts: [
            ghosts.first().copied().unwrap_or(0),
            ghosts.get(1).copied().unwrap_or(0),
        ],
        runner,
        exit,
        cherry,
        centre,
    }
}

fn maps() -> &'static [BuiltMap] {
    static MAPS: OnceLock<Vec<BuiltMap>> = OnceLock::new();
    MAPS.get_or_init(|| MAP_DEFS.iter().map(build_map).collect())
}

fn map_for(id: &str) -> Option<&'static BuiltMap> {
    maps().iter().find(|m| m.id == id)
}

fn default_map() -> &'static BuiltMap {
    &maps()[0]
}

fn map_xml(map: &BuiltMap) -> Value {
    json!({ "id": map.id, "name": map.name, "cols": COLS, "rows": ROWS, "grid": map.grid })
}

/// Startup check, printed by the server at boot: a malformed grid is a bug in
/// this file, and it should say so rather than behave strangely in a match.
pub fn map_issues() -> Vec<String> {
    let mut issues = Vec::new();
    for def in MAP_DEFS.iter() {
        let mut bad_shape = false;
        for (y, row) in def.rows.iter().enumerate() {
            let n: usize = row.iter().map(|u| u.chars().count()).sum();
            if n != COLS - 2 {
                issues.push(format!(
                    "{}: row {y} is {n} cells, want {}",
                    def.id,
                    COLS - 2
                ));
                bad_shape = true;
            }
            for unit in row.iter() {
                if unit.chars().count() != 5 {
                    issues.push(format!("{}: unit {unit:?} is not five cells", def.id));
                    bad_shape = true;
                }
            }
        }
        let map = build_map(def);
        if map.grid.len() != ROWS {
            issues.push(format!("{}: {} rows, want {ROWS}", def.id, map.grid.len()));
            bad_shape = true;
        }
        if bad_shape {
            continue;
        }
        // Every authored orb must be on the floor: one in a wall would make
        // the fourteen needed to open the exit impossible to reach.
        for (x, y) in def.orbs.iter() {
            let cell = cell_at(*x, *y);
            if !map.walkable(cell) {
                issues.push(format!("{}: orb at ({x},{y}) is inside a wall", def.id));
            }
        }
        if map.orbs.len() != 20 {
            issues.push(format!(
                "{}: {} orbs on the floor, want 20",
                def.id,
                map.orbs.len()
            ));
        }
        if map.ghosts[0] == map.ghosts[1] {
            issues.push(format!("{}: needs two ghost spawns", def.id));
        }
        let fixed = [
            (map.runner, "runner spawn"),
            (map.exit, "exit"),
            (map.cherry, "cherry"),
            (map.centre, "centre respawn"),
        ];
        for (cell, name) in fixed {
            if cell == 0 || !map.walkable(cell) {
                issues.push(format!("{}: missing or walled {}", def.id, name));
            }
        }
        if map.exit == map.centre || map.cherry == map.centre || map.exit == map.cherry {
            issues.push(format!(
                "{}: exit, cherry and centre must be three different cells",
                def.id
            ));
        }
        let dist = bfs(&map, map.runner);
        let unreachable = (0..COLS * ROWS)
            .filter(|c| map.walkable(*c) && dist[*c] < 0)
            .count();
        if unreachable > 0 {
            issues.push(format!("{}: {unreachable} floor cells unreachable", def.id));
        }
        for (i, spawn) in map.ghosts.iter().enumerate() {
            let d = dist[*spawn];
            if d < 8 {
                issues.push(format!(
                    "{}: ghost {i} starts {d} cells from the runner, want 8+",
                    def.id
                ));
            }
        }
        let ways_in = [Dir::Up, Dir::Down, Dir::Left, Dir::Right]
            .iter()
            .filter(|d| neighbour(&map, map.exit, **d).is_some())
            .count();
        if ways_in < 2 {
            issues.push(format!("{}: exit has {ways_in} way in, want 2+", def.id));
        }
    }
    issues
}

fn bfs(map: &BuiltMap, from: usize) -> Vec<i32> {
    let mut dist = vec![-1i32; COLS * ROWS];
    if !map.walkable(from) {
        return dist;
    }
    dist[from] = 0;
    let mut queue = VecDeque::new();
    queue.push_back(from);
    while let Some(cell) = queue.pop_front() {
        for dir in [Dir::Up, Dir::Down, Dir::Left, Dir::Right] {
            if let Some(next) = neighbour(map, cell, dir) {
                if dist[next] < 0 {
                    dist[next] = dist[cell] + 1;
                    queue.push_back(next);
                }
            }
        }
    }
    dist
}

// ---------- movement ----------

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Dir {
    Up,
    Down,
    Left,
    Right,
}

impl Dir {
    fn parse(s: &str) -> Option<Dir> {
        match s {
            "up" => Some(Dir::Up),
            "down" => Some(Dir::Down),
            "left" => Some(Dir::Left),
            "right" => Some(Dir::Right),
            _ => None,
        }
    }

    fn as_str(self) -> &'static str {
        match self {
            Dir::Up => "up",
            Dir::Down => "down",
            Dir::Left => "left",
            Dir::Right => "right",
        }
    }

    fn opposite(self) -> Dir {
        match self {
            Dir::Up => Dir::Down,
            Dir::Down => Dir::Up,
            Dir::Left => Dir::Right,
            Dir::Right => Dir::Left,
        }
    }

    fn delta(self) -> (i32, i32) {
        match self {
            Dir::Up => (0, -1),
            Dir::Down => (0, 1),
            Dir::Left => (-1, 0),
            Dir::Right => (1, 0),
        }
    }
}

fn neighbour(map: &BuiltMap, cell: usize, dir: Dir) -> Option<usize> {
    let x = (cell % COLS) as i32;
    let y = (cell / COLS) as i32;
    let (dx, dy) = dir.delta();
    let nx = x + dx;
    let ny = y + dy;
    if nx < 0 || ny < 0 || nx >= COLS as i32 || ny >= ROWS as i32 {
        return None;
    }
    let next = ny as usize * COLS + nx as usize;
    if map.walkable(next) {
        Some(next)
    } else {
        None
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum CharId {
    Runner,
    Ghost1,
    Ghost2,
}

impl CharId {
    fn as_str(self) -> &'static str {
        match self {
            CharId::Runner => "runner",
            CharId::Ghost1 => "ghost1",
            CharId::Ghost2 => "ghost2",
        }
    }
}

/// One independent character: its own cell, progress toward the next cell,
/// current direction and the direction it wants next. `frac` is the fraction
/// of the way from `cell` toward the neighbour in `dir`.
#[derive(Clone)]
struct Char {
    id: CharId,
    cell: usize,
    frac: f64,
    dir: Option<Dir>,
    wanted: Option<Dir>,
    prev_cell: usize,
}

impl Char {
    fn new(id: CharId, cell: usize) -> Char {
        Char {
            id,
            cell,
            frac: 0.0,
            dir: None,
            wanted: None,
            prev_cell: cell,
        }
    }
}

/// A swipe: queue the turn. Reversing is allowed anywhere; everything else
/// happens at the next cell centre where that direction is open.
fn apply_dir(map: &BuiltMap, ch: &mut Char, dir: Dir) {
    if ch.dir == Some(dir) {
        ch.wanted = None;
        return;
    }
    if ch.dir == Some(dir.opposite()) {
        if let Some(next) = neighbour(map, ch.cell, dir.opposite()) {
            ch.cell = next;
            ch.frac = 1.0 - ch.frac;
            ch.dir = Some(dir);
            ch.wanted = None;
            return;
        }
    }
    ch.wanted = Some(dir);
}

/// Move `dist` cells forward. Returns the cells entered, in order, so the
/// caller can collect orbs, eat the cherry and reach the exit.
fn advance(map: &BuiltMap, ch: &mut Char, mut dist: f64) -> Vec<usize> {
    let mut entered = Vec::new();
    let mut guard = 0;
    while dist > 0.0 && guard < 64 {
        guard += 1;
        if ch.dir.is_none() {
            match ch.wanted {
                Some(want) if neighbour(map, ch.cell, want).is_some() => {
                    ch.dir = Some(want);
                    ch.wanted = None;
                    ch.frac = 0.0;
                }
                Some(_) => {
                    // Facing a wall the queue cannot use: drop it and stop.
                    ch.wanted = None;
                    break;
                }
                None => break,
            }
        }
        let dir = match ch.dir {
            Some(d) => d,
            None => break,
        };
        let next = match neighbour(map, ch.cell, dir) {
            Some(n) => n,
            None => {
                ch.dir = None;
                ch.frac = 0.0;
                continue;
            }
        };
        let to_end = 1.0 - ch.frac;
        if dist >= to_end {
            dist -= to_end;
            ch.cell = next;
            ch.frac = 0.0;
            entered.push(next);
            // At the centre the queued turn is taken, Pac-Man style.
            if let Some(want) = ch.wanted {
                if want != dir && neighbour(map, next, want).is_some() {
                    ch.dir = Some(want);
                    ch.wanted = None;
                }
            }
        } else {
            ch.frac += dist;
            dist = 0.0;
        }
    }
    entered
}

// ---------- round ----------

#[derive(Clone, Copy, PartialEq, Eq)]
enum CherryState {
    Waiting,
    Spawned,
    Eaten,
}

impl CherryState {
    fn as_str(self) -> &'static str {
        match self {
            CherryState::Waiting => "waiting",
            CherryState::Spawned => "spawned",
            CherryState::Eaten => "eaten",
        }
    }
}

struct RoundOver {
    reason: &'static str, // capture | escape | time
    time_ms: i32,
}

enum Event {
    OrbsUnlocked,
    CherrySpawned,
    CherryRunner,
    CherryGhost(usize),
    GhostEaten(usize),
    Dash,
    Surge(usize),
    Escape,
    Capture(usize),
}

struct Round {
    map: &'static BuiltMap,
    chars: [Char; 3],
    orbs_left: Vec<usize>,
    orbs_banked: u32,
    exit_open: bool,
    cherry: CherryState,
    cherry_spawns: u8,
    clock_ms: i32,
    power_ms: i32,
    dash_charges: u8,
    dash_toward: u8,
    dash_ms: i32,
    surge_ghost: Option<usize>,
    surge_ms: i32,
    surge_cd_ms: i32,
    boost_ghost: Option<usize>,
    boost_ms: i32,
    stun: [i32; 2],
    contact: [i32; 2],
    cherries: [u32; 2], // [runner, chaser]
    ghosts_eaten: u32,
    over: Option<RoundOver>,
}

impl Round {
    fn new(map: &'static BuiltMap) -> Round {
        Round {
            map,
            chars: [
                Char::new(CharId::Runner, map.runner),
                Char::new(CharId::Ghost1, map.ghosts[0]),
                Char::new(CharId::Ghost2, map.ghosts[1]),
            ],
            orbs_left: map.orbs.clone(),
            orbs_banked: 0,
            exit_open: false,
            cherry: CherryState::Waiting,
            cherry_spawns: 0,
            clock_ms: ROUND_MS,
            power_ms: 0,
            dash_charges: 0,
            dash_toward: 0,
            dash_ms: 0,
            surge_ghost: None,
            surge_ms: 0,
            surge_cd_ms: 0,
            boost_ghost: None,
            boost_ms: 0,
            stun: [0, 0],
            contact: [0, 0],
            cherries: [0, 0],
            ghosts_eaten: 0,
            over: None,
        }
    }

    fn elapsed_ms(&self) -> i32 {
        ROUND_MS - self.clock_ms
    }

    /// Speed per character in cells per second, boosts capped at +50 percent.
    fn speeds(&self) -> [f64; 3] {
        let vulnerable = self.power_ms > 0;
        let mut runner_boost = 0.0;
        if self.dash_ms > 0 {
            runner_boost += DASH_MULT;
        }
        let mut out = [RUNNER_SPEED * (1.0 + runner_boost.min(BOOST_CAP)), 0.0, 0.0];
        for i in 0..2 {
            let mut boost = 0.0;
            if self.surge_ghost == Some(i) && self.surge_ms > 0 {
                boost += SURGE_MULT;
            }
            if self.boost_ghost == Some(i) && self.boost_ms > 0 {
                boost += CHERRY_BOOST_MULT;
            }
            let mut speed = GHOST_SPEED * (1.0 + boost.min(BOOST_CAP));
            if vulnerable {
                speed *= VULNERABLE_MULT;
            }
            out[i + 1] = speed;
        }
        out
    }

    fn char_state(&self, index: usize) -> &'static str {
        if index > 0 && self.stun[index - 1] > 0 {
            return "stunned";
        }
        if index == 0 {
            if self.dash_ms > 0 {
                return "dashing";
            }
            return "normal";
        }
        if self.power_ms > 0 {
            return "vulnerable";
        }
        let g = index - 1;
        if (self.surge_ghost == Some(g) && self.surge_ms > 0)
            || (self.boost_ghost == Some(g) && self.boost_ms > 0)
        {
            return "boosted";
        }
        "normal"
    }

    fn step(&mut self, dt: i32) -> Vec<Event> {
        let mut events = Vec::new();
        if self.over.is_some() {
            return events;
        }
        self.clock_ms = (self.clock_ms - dt).max(0);
        self.dash_ms = (self.dash_ms - dt).max(0);
        self.surge_ms = (self.surge_ms - dt).max(0);
        self.surge_cd_ms = (self.surge_cd_ms - dt).max(0);
        self.boost_ms = (self.boost_ms - dt).max(0);
        if self.surge_ms == 0 {
            self.surge_ghost = None;
        }
        if self.boost_ms == 0 {
            self.boost_ghost = None;
        }
        if self.power_ms > 0 {
            self.power_ms = (self.power_ms - dt).max(0);
        }
        for i in 0..2 {
            self.stun[i] = (self.stun[i] - dt).max(0);
        }

        // The contested cherry, at 30s and 75s into the round. One at a time: a
        // cherry still on the board at 75s stays and no second one spawns.
        if self.cherry_spawns == 0 && self.elapsed_ms() >= CHERRY_AT_MS[0] {
            self.cherry = CherryState::Spawned;
            self.cherry_spawns = 1;
            events.push(Event::CherrySpawned);
        } else if self.cherry_spawns == 1 && self.elapsed_ms() >= CHERRY_AT_MS[1] {
            if self.cherry == CherryState::Eaten {
                self.cherry = CherryState::Spawned;
                events.push(Event::CherrySpawned);
            }
            self.cherry_spawns = 2;
        }

        let map = self.map;
        let speeds = self.speeds();
        let step_len = dt as f64 / 1000.0;
        for ch in self.chars.iter_mut() {
            ch.prev_cell = ch.cell;
        }

        // Runner first: she keeps the ties the spec leaves to tick order.
        let entered = advance(map, &mut self.chars[0], speeds[0] * step_len);
        for cell in entered {
            if let Some(pos) = self.orbs_left.iter().position(|c| *c == cell) {
                self.orbs_left.remove(pos);
                self.orbs_banked += 1;
                if self.dash_charges == 0 {
                    self.dash_toward += 1;
                    if self.dash_toward >= 5 {
                        self.dash_charges = 1;
                        self.dash_toward = 0;
                    }
                }
                if self.orbs_banked == ORBS_TO_OPEN && !self.exit_open {
                    self.exit_open = true;
                    events.push(Event::OrbsUnlocked);
                }
            }
            if self.cherry == CherryState::Spawned && cell == map.cherry {
                self.cherry = CherryState::Eaten;
                self.cherries[0] += 1;
                self.power_ms = POWER_MS;
                // Power mode cancels a ghost's cherry boost.
                self.boost_ghost = None;
                self.boost_ms = 0;
                events.push(Event::CherryRunner);
            }
            if self.exit_open && cell == map.exit {
                self.over = Some(RoundOver {
                    reason: "escape",
                    time_ms: self.elapsed_ms(),
                });
                events.push(Event::Escape);
                break;
            }
        }
        if self.over.is_some() {
            return events;
        }

        for g in 0..2 {
            if self.stun[g] > 0 {
                continue; // frozen at the centre until the stun ends
            }
            let entered = advance(map, &mut self.chars[g + 1], speeds[g + 1] * step_len);
            for cell in entered {
                if self.cherry == CherryState::Spawned && cell == map.cherry {
                    self.cherry = CherryState::Eaten;
                    self.cherries[1] += 1;
                    self.boost_ghost = Some(g);
                    self.boost_ms = CHERRY_BOOST_MS;
                    events.push(Event::CherryGhost(g));
                }
            }
        }

        // Contact, on the server's own positions. A ghost inside its latency grace
        // (or a stun) cannot capture, and a duplicate contact cannot count twice.
        let runner_cell = self.chars[0].cell;
        let runner_prev = self.chars[0].prev_cell;
        for g in 0..2 {
            if self.stun[g] > 0 {
                self.contact[g] = 0;
                continue;
            }
            let ghost_cell = self.chars[g + 1].cell;
            let ghost_prev = self.chars[g + 1].prev_cell;
            let same = ghost_cell == runner_cell;
            let crossed = ghost_prev != ghost_cell
                && ghost_prev == runner_cell
                && ghost_cell == runner_prev;
            self.contact[g] = if same { self.contact[g] + 1 } else { 0 };
            if !(crossed || self.contact[g] >= CONTACT_TICKS) {
                continue;
            }
            if self.power_ms > 0 {
                let centre = self.map.centre;
                let ghost = &mut self.chars[g + 1];
                ghost.cell = centre;
                ghost.frac = 0.0;
                ghost.dir = None;
                ghost.wanted = None;
                ghost.prev_cell = centre;
                self.stun[g] = STUN_MS;
                self.contact[g] = 0;
                self.ghosts_eaten += 1;
                if self.surge_ghost == Some(g) {
                    self.surge_ghost = None;
                    self.surge_ms = 0;
                }
                events.push(Event::GhostEaten(g));
            } else {
                self.over = Some(RoundOver {
                    reason: "capture",
                    time_ms: self.elapsed_ms(),
                });
                events.push(Event::Capture(g));
                break;
            }
        }

        if self.over.is_none() && self.clock_ms == 0 {
            self.over = Some(RoundOver {
                reason: "time",
                time_ms: ROUND_MS,
            });
        }
        events
    }
}

// ---------- match ----------

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Lobby,
    Countdown,
    Playing,
    RoundResult,
    Finished,
}

impl Phase {
    fn as_str(self) -> &'static str {
        match self {
            Phase::Lobby => "lobby",
            Phase::Countdown => "countdown",
            Phase::Playing => "playing",
            Phase::RoundResult => "round_result",
            Phase::Finished => "finished",
        }
    }
}

struct Queued {
    slot: u8,
    kind: String,
    character: String,
    dir: Option<String>,
}

/// One running match, owned by the engine task and held in `AppState.maze`.
pub struct Live {
    game_id: Uuid,
    couple_id: Uuid,
    slots: [Uuid; 2], // [creator, partner]
    map_id: &'static str,
    /// Who runs round one; round two is always the other way round.
    creator_runs: bool,
    phase: Phase,
    round_no: u8,
    runner_slot: u8,
    wins: [u8; 2],
    orbs_by_slot: [u32; 2],
    capture_best_ms: [Option<i32>; 2],
    rounds: Vec<Value>,
    result: Option<Value>,
    phase_ms: i32,
    round: Option<Round>,
    queued: Vec<Queued>,
    beat_ms: [u64; 2],
    seen: [bool; 2],
    now_ms: u64,
    pause_ms: i32,
    pause_used: [bool; 2],
    banner: Option<String>,
    snapshot_now: bool,
    stop_in: i32,
    aborted: bool,
}

struct Step {
    game_id: Uuid,
    couple_id: Uuid,
    snapshot: Option<Value>,
    logs: Vec<(Uuid, String)>,
    persist: Option<Value>,
    finish: Option<(Option<Uuid>, bool)>,
    stop: bool,
}

impl Live {
    /// `creator_chaser` is only the round-one assignment; round two always
    /// swaps, so one field on the match cannot disagree with itself later.
    fn new(
        game_id: Uuid,
        couple_id: Uuid,
        slots: [Uuid; 2],
        map_id: &'static str,
        creator_chaser: bool,
    ) -> Live {
        Live {
            game_id,
            couple_id,
            slots,
            map_id,
            creator_runs: !creator_chaser,
            phase: Phase::Lobby,
            round_no: 1,
            runner_slot: if creator_chaser { 1 } else { 0 },
            wins: [0, 0],
            orbs_by_slot: [0, 0],
            capture_best_ms: [None, None],
            rounds: Vec::new(),
            result: None,
            phase_ms: 0,
            round: None,
            queued: Vec::new(),
            beat_ms: [0, 0],
            seen: [false, false],
            now_ms: 0,
            pause_ms: 0,
            pause_used: [false, false],
            banner: None,
            snapshot_now: true,
            stop_in: 0,
            aborted: false,
        }
    }

    fn slot_of(&self, user: Uuid) -> Option<u8> {
        self.slots.iter().position(|s| *s == user).map(|i| i as u8)
    }

    fn mark_present(&mut self, slot: u8) {
        let i = slot as usize;
        self.beat_ms[i] = self.now_ms;
        self.seen[i] = true;
        // Both phones in the lobby: the countdown starts on the second one.
        if self.phase == Phase::Lobby && self.seen[0] && self.seen[1] {
            self.begin_round(1);
        }
    }

    fn beat_fresh(&self, slot: usize) -> bool {
        self.now_ms.saturating_sub(self.beat_ms[slot]) <= BEAT_STALE_MS
    }

    fn mark_beat(&mut self, slot: u8) {
        self.beat_ms[slot as usize] = self.now_ms;
    }

    fn begin_round(&mut self, round_no: u8) {
        self.round_no = round_no;
        // Round one is as picked; round two always swaps, so each player
        // plays both roles in a match.
        let creator_is_runner = if round_no == 1 {
            self.creator_runs
        } else {
            !self.creator_runs
        };
        self.runner_slot = if creator_is_runner { 0 } else { 1 };
        let map = map_for(self.map_id).unwrap_or_else(default_map);
        self.round = Some(Round::new(map));
        self.phase = Phase::Countdown;
        self.phase_ms = COUNTDOWN_MS;
        self.pause_ms = 0;
        self.pause_used = [false, false];
        self.result = None;
        self.banner = None;
        self.snapshot_now = true;
    }

    fn state_json(&self) -> Value {
        json!({
            "phase": if self.phase == Phase::Finished { "finished" } else if self.round.is_some() { "playing" } else { "lobby" },
            "map_id": self.map_id,
            "round": self.round_no,
            "creator_role": if self.creator_runs { "runner" } else { "chaser" },
            "runner": self.slots[self.runner_slot as usize],
            "chaser": self.slots[(1 - self.runner_slot) as usize],
            "players": [self.slots[0], self.slots[1]],
            "wins": [self.wins[0], self.wins[1]],
            "orbs": [self.orbs_by_slot[0], self.orbs_by_slot[1]],
            "rounds": self.rounds,
        })
    }

    fn apply(&mut self, user: Uuid, inputs: &[Input]) {
        let Some(slot) = self.slot_of(user) else {
            return;
        };
        self.beat_ms[slot as usize] = self.now_ms;
        for input in inputs {
            self.queued.push(Queued {
                slot,
                kind: input.kind.clone(),
                character: input.character.clone(),
                dir: input.dir.clone(),
            });
        }
    }

    /// Queued input lands on tick boundaries, and is checked against the
    /// sender's role, the phase and the character's own state.
    fn drain_input(&mut self) -> Vec<Event> {
        let mut events = Vec::new();
        let queued = std::mem::take(&mut self.queued);
        if queued.is_empty() || self.phase != Phase::Playing {
            return events;
        }
        let runner_slot = self.runner_slot;
        for q in queued {
            let index = match q.character.as_str() {
                "runner" => 0usize,
                "ghost1" => 1,
                "ghost2" => 2,
                _ => continue,
            };
            if (index == 0) != (q.slot == runner_slot) {
                continue; // that character is not this player's
            }
            let Some(round) = self.round.as_mut() else {
                continue;
            };
            if round.over.is_some() {
                break;
            }
            if index > 0 && round.stun[index - 1] > 0 {
                continue; // a stunned ghost takes no input
            }
            match q.kind.as_str() {
                "dir" => {
                    if let Some(dir) = q.dir.as_deref().and_then(Dir::parse) {
                        apply_dir(round.map, &mut round.chars[index], dir);
                    }
                }
                "ability" => {
                    if index == 0 {
                        if round.dash_charges > 0 {
                            round.dash_charges = 0;
                            round.dash_ms = DASH_MS;
                            events.push(Event::Dash);
                        }
                    } else if round.surge_cd_ms == 0
                        && round.power_ms == 0
                        && round.stun[index - 1] == 0
                    {
                        round.surge_ghost = Some(index - 1);
                        round.surge_ms = SURGE_MS;
                        round.surge_cd_ms = SURGE_CD_MS;
                        events.push(Event::Surge(index - 1));
                    }
                }
                _ => {}
            }
        }
        events
    }

    fn tick(&mut self, dt: i32) -> Step {
        self.now_ms += dt.max(0) as u64;
        let mut out = Step {
            game_id: self.game_id,
            couple_id: self.couple_id,
            snapshot: None,
            logs: Vec::new(),
            persist: None,
            finish: None,
            stop: false,
        };

        if self.aborted {
            out.stop = true;
            return out;
        }

        if self.phase == Phase::Finished {
            self.stop_in -= 1;
            if self.stop_in <= 0 {
                out.stop = true;
            }
            self.snapshot_now = true;
            out.snapshot = Some(self.snapshot());
            return out;
        }

        // Both phones gone: stop and wait for a rejoin instead of running a
        // round nobody is playing. A lobby that never filled waits forever.
        let joined = self.seen[0] || self.seen[1];
        if joined
            && self.now_ms.saturating_sub(self.beat_ms[0]) > ABANDON_MS
            && self.now_ms.saturating_sub(self.beat_ms[1]) > ABANDON_MS
        {
            out.stop = true;
            return out;
        }

        let mut events = self.drain_input();

        match self.phase {
            Phase::Lobby => {}
            Phase::Countdown => {
                self.phase_ms -= dt;
                if self.phase_ms <= 0 {
                    self.phase = Phase::Playing;
                    self.phase_ms = 0;
                    self.snapshot_now = true;
                    let runner = self.slots[self.runner_slot as usize];
                    out.logs.push((
                        runner,
                        format!(
                            "Round {} in {}: roles {}.",
                            self.round_no,
                            map_for(self.map_id).map(|m| m.name).unwrap_or("the maze"),
                            if self.round_no == 1 {
                                "as picked"
                            } else {
                                "swapped"
                            }
                        ),
                    ));
                }
            }
            Phase::Playing => {
                self.check_pause();
                let frozen = self.pause_ms > 0;
                if let Some(round) = self.round.as_mut() {
                    if !frozen {
                        events.extend(round.step(dt));
                    }
                }
                if self.round.as_ref().and_then(|r| r.over.as_ref()).is_some() {
                    self.finish_round(&mut out);
                }
            }
            Phase::RoundResult => {
                self.phase_ms -= dt;
                if self.phase_ms <= 0 {
                    if self.round_no < 2 {
                        self.begin_round(2);
                        let runner = self.slots[self.runner_slot as usize];
                        out.logs.push((runner, "Round two. Roles swap.".to_string()));
                    } else {
                        self.finish_match(&mut out);
                    }
                }
            }
            Phase::Finished => {}
        }

        for event in events {
            self.describe(event, &mut out);
        }

        self.snapshot_now |= self.now_ms % (TICK_MS * SNAPSHOT_EVERY) == 0;
        if self.snapshot_now {
            self.snapshot_now = false;
            out.snapshot = Some(self.snapshot());
        }
        out
    }

    /// A round pauses for up to 20 seconds when a phone drops, once per
    /// round per player, then play resumes with the character idle.
    fn check_pause(&mut self) {
        if self.pause_ms > 0 {
            self.pause_ms -= TICK_MS as i32;
            let both_back = self.beat_fresh(0) && self.beat_fresh(1);
            if self.pause_ms <= 0 || both_back {
                self.pause_ms = 0;
                self.banner = None;
                self.snapshot_now = true;
            }
            return;
        }
        for slot in 0..2 {
            // Only a phone that arrived can drop: one that has never sent a
            // heartbeat is still in the lobby, not disconnected.
            if self.seen[slot] && !self.beat_fresh(slot) && !self.pause_used[slot] {
                self.pause_used[slot] = true;
                self.pause_ms = PAUSE_MS;
                self.banner = Some("Reconnecting".to_string());
                self.snapshot_now = true;
                return;
            }
        }
    }

    fn describe(&mut self, event: Event, out: &mut Step) {
        let runner = self.slots[self.runner_slot as usize];
        let chaser = self.slots[(1 - self.runner_slot) as usize];
        match event {
            Event::OrbsUnlocked => {
                self.banner = Some("Exit open".to_string());
                self.snapshot_now = true;
                out.logs
                    .push((runner, "Fourteenth orb. The exit is open.".to_string()));
            }
            Event::CherrySpawned => {
                self.banner = Some("Cherry is contested".to_string());
                self.snapshot_now = true;
                out.logs.push((runner, "Cherry spawned in the middle.".to_string()));
            }
            Event::CherryRunner => {
                self.banner = Some("Power mode".to_string());
                self.snapshot_now = true;
                out.logs.push((runner, "Runner ate the cherry: power mode.".to_string()));
            }
            Event::CherryGhost(g) => {
                self.banner = Some("Ghost took the cherry".to_string());
                self.snapshot_now = true;
                out.logs.push((
                    chaser,
                    format!("Ghost {} ate the cherry: speed boost.", g + 1),
                ));
            }
            Event::GhostEaten(g) => {
                self.snapshot_now = true;
                out.logs.push((
                    runner,
                    format!("Ghost {} was eaten. Back at the centre.", g + 1),
                ));
            }
            Event::Dash => {
                self.snapshot_now = true;
            }
            Event::Surge(g) => {
                self.snapshot_now = true;
                out.logs.push((chaser, format!("Ghost {} surged.", g + 1)));
            }
            Event::Escape | Event::Capture(_) => {}
        }
    }

    fn finish_round(&mut self, out: &mut Step) {
        // Read the round's facts out before anything else touches self: the
        // result is fixed the moment the server validated it.
        let Some((reason, time_ms, orbs_banked, cherries_runner, cherries_chaser, ghosts_eaten)) =
            self.round.as_ref().and_then(|round| {
                round.over.as_ref().map(|over| {
                    (
                        over.reason,
                        over.time_ms,
                        round.orbs_banked,
                        round.cherries[0],
                        round.cherries[1],
                        round.ghosts_eaten,
                    )
                })
            })
        else {
            return;
        };
        let chaser = self.slots[(1 - self.runner_slot) as usize];
        let winner_slot: u8 = if reason == "capture" {
            1 - self.runner_slot
        } else {
            self.runner_slot
        };
        self.wins[winner_slot as usize] += 1;
        self.orbs_by_slot[self.runner_slot as usize] += orbs_banked;
        if reason == "capture" {
            let slot = (1 - self.runner_slot) as usize;
            self.capture_best_ms[slot] = Some(match self.capture_best_ms[slot] {
                Some(prev) => prev.min(time_ms),
                None => time_ms,
            });
        }
        let result = json!({
            "round": self.round_no,
            "winner_role": if reason == "capture" { "chaser" } else { "runner" },
            "reason": reason,
            "time_ms": time_ms,
            "orbs_banked": orbs_banked,
            "cherries_runner": cherries_runner,
            "cherries_chaser": cherries_chaser,
            "ghosts_eaten": ghosts_eaten,
            "runner_slot": self.runner_slot,
        });
        let line = match reason {
            "capture" => format!(
                "Chasers took round {} by capture at {} ({} orbs).",
                self.round_no,
                clock_text(time_ms),
                orbs_banked
            ),
            "escape" => format!(
                "Runner escaped in round {} at {} ({} orbs).",
                self.round_no,
                clock_text(time_ms),
                orbs_banked
            ),
            _ => format!(
                "Runner survived round {} to the whistle ({} orbs).",
                self.round_no, orbs_banked
            ),
        };
        out.logs.push((chaser, line));
        self.rounds.push(result.clone());
        self.result = Some(result);
        self.phase = Phase::RoundResult;
        self.phase_ms = RESULT_MS;
        self.banner = None;
        self.snapshot_now = true;
        out.persist = Some(self.state_json());
    }

    fn finish_match(&mut self, out: &mut Step) {
        self.phase = Phase::Finished;
        self.phase_ms = 0;
        self.snapshot_now = true;
        self.stop_in = (2_000 / TICK_MS as i32).max(1);
        let (winner, draw) = self.decide();
        out.finish = Some((winner, draw));
        out.persist = Some(self.state_json());
        let line = if draw {
            "Match drawn: round wins, orbs and capture time all level.".to_string()
        } else {
            "Match over.".to_string()
        };
        out.logs.push((self.slots[0], line));
        out.snapshot = Some(self.snapshot());
    }

    /// Round wins first, then orbs banked as runner, then the faster capture,
    /// and a draw is a fine result for a couples game.
    fn decide(&self) -> (Option<Uuid>, bool) {
        let (a, b) = (self.wins[0], self.wins[1]);
        if a != b {
            return (Some(self.slots[if a > b { 0 } else { 1 }]), false);
        }
        let (oa, ob) = (self.orbs_by_slot[0], self.orbs_by_slot[1]);
        if oa != ob {
            return (Some(self.slots[if oa > ob { 0 } else { 1 }]), false);
        }
        match (self.capture_best_ms[0], self.capture_best_ms[1]) {
            (Some(x), Some(y)) if x != y => {
                (Some(self.slots[if x < y { 0 } else { 1 }]), false)
            }
            _ => (None, true),
        }
    }

    fn snapshot(&self) -> Value {
        let mut chars = Vec::new();
        let mut orbs: Vec<usize> = Vec::new();
        let mut power_ms = 0;
        let mut dash = json!({ "charges": 0, "toward": 0 });
        let mut surge = json!({ "ghost": Value::Null, "ms": 0, "ready_ms": 0 });
        let mut stun = [0, 0];
        let mut clock_ms = ROUND_MS;
        let mut cherry = CherryState::Waiting;
        let mut exit_open = false;
        let mut banked = 0;
        if let Some(round) = self.round.as_ref() {
            let speeds = round.speeds();
            for (i, ch) in round.chars.iter().enumerate() {
                chars.push(json!({
                    "id": ch.id.as_str(),
                    "cell": ch.cell,
                    "frac": ch.frac,
                    "dir": ch.dir.map(|d| d.as_str()),
                    "state": round.char_state(i),
                    "speed": speeds[i],
                }));
            }
            orbs = round.orbs_left.clone();
            power_ms = round.power_ms;
            dash = json!({ "charges": round.dash_charges, "toward": round.dash_toward });
            surge = json!({
                "ghost": round.surge_ghost.map(|g| g as u64),
                "ms": round.surge_ms,
                "ready_ms": round.surge_cd_ms,
            });
            stun = round.stun;
            clock_ms = round.clock_ms;
            cherry = round.cherry;
            exit_open = round.exit_open;
            banked = round.orbs_banked;
        }
        json!({
            "game_id": self.game_id,
            "phase": self.phase.as_str(),
            "round": self.round_no,
            "clock_ms": clock_ms,
            "countdown_ms": if self.phase == Phase::Countdown { self.phase_ms } else { 0 },
            "result_ms": if self.phase == Phase::RoundResult { self.phase_ms } else { 0 },
            "map_id": self.map_id,
            "chars": chars,
            "orbs_left": orbs,
            "orbs_banked": banked,
            "orbs_to_open": ORBS_TO_OPEN,
            "exit_open": exit_open,
            "cherry": { "state": cherry.as_str() },
            "power_ms": power_ms,
            "dash": dash,
            "surge": surge,
            "stun": stun,
            // Slots, not user ids: each phone knows its own slot from the
            // HTTP response, so one broadcast serves both screens.
            "runner_slot": self.runner_slot,
            "wins": [self.wins[0], self.wins[1]],
            "result": self.result,
            "banner": self.banner,
            "reconnecting": self.pause_ms > 0,
            "now_ms": self.now_ms,
            "version": self.rounds.len() as u64 + self.round_no as u64,
        })
    }
}

fn clock_text(ms: i32) -> String {
    let secs = (ms / 1000).max(0);
    format!("{}:{:02}", secs / 60, secs % 60)
}

// ---------- http ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Input {
    pub kind: String, // dir | ability
    pub character: String, // runner | ghost1 | ghost2
    pub dir: Option<String>, // up | down | left | right, for kind=dir
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct InputBody {
    pub inputs: Vec<Input>,
}

async fn partner_id(state: &AppState, couple_id: Uuid, me: Uuid) -> ApiResult<Uuid> {
    sqlx::query_scalar(
        "SELECT user_id FROM couple_members WHERE couple_id=$1 AND user_id<>$2 LIMIT 1",
    )
    .bind(couple_id)
    .bind(me)
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| ApiError::bad_request("no_partner"))
}

async fn load_row(
    state: &AppState,
    couple_id: Uuid,
    id: Uuid,
) -> ApiResult<(String, String, Uuid, Value)> {
    let row: Option<(String, String, Uuid, Value)> = sqlx::query_as(
        "SELECT kind, status, created_by, state FROM games WHERE id=$1 AND couple_id=$2",
    )
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    row.ok_or_else(ApiError::not_found)
}

/// Maze routes only accept Maze Chase rows; another game's id is a 404.
async fn load_maze_row(
    state: &AppState,
    couple_id: Uuid,
    id: Uuid,
) -> ApiResult<(String, Uuid, Value)> {
    let (kind, status, creator, saved) = load_row(state, couple_id, id).await?;
    if !is_kind(&kind) {
        return Err(ApiError::not_found());
    }
    Ok((status, creator, saved))
}

fn creator_chaser_from(state: &Value) -> bool {
    state
        .get("creator_role")
        .and_then(Value::as_str)
        .map(|r| r != "runner")
        .unwrap_or(true)
}

fn map_id_from(state: &Value) -> &'static str {
    let wanted = state.get("map_id").and_then(Value::as_str).unwrap_or("classic");
    map_for(wanted).map(|m| m.id).unwrap_or("classic")
}

/// Create the invite. The creator picks the map and the role; the partner
/// accepts from the Games tile, exactly like the other two-phone boards.
pub async fn create(
    state: &AppState,
    auth: &AuthUser,
    body: &GameCreateBody,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    state.rate_limit(&format!("maze:{}", auth.user_id), 30, 3600)?;
    let sent = body.state.clone().unwrap_or_else(|| json!({}));
    let map = map_for(sent.get("map_id").and_then(Value::as_str).unwrap_or("classic"))
        .ok_or_else(|| ApiError::bad_request("invalid_map"))?;
    let role = sent
        .get("creator_role")
        .and_then(Value::as_str)
        .unwrap_or("chaser");
    if role != "chaser" && role != "runner" {
        return Err(ApiError::bad_request("invalid_role"));
    }
    if body.secret.is_some() {
        return Err(ApiError::bad_request("invalid_secret"));
    }
    let partner = partner_id(state, couple_id, auth.user_id).await?;
    let id = Uuid::new_v4();
    let game_state = json!({
        "phase": "lobby",
        "map_id": map.id,
        "creator_role": role,
        "round": 1,
        "players": [auth.user_id, partner],
        "wins": [0, 0],
        "rounds": [],
    });
    // Serialise creates for this couple: one live Maze Chase per couple,
    // even when both phones tap Invite at the same moment.
    let mut tx = state.pool.begin().await?;
    sqlx::query("SELECT id FROM couples WHERE id=$1 FOR UPDATE")
        .bind(couple_id)
        .fetch_one(&mut *tx)
        .await?;
    let open: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM games WHERE couple_id=$1 AND kind=$2 AND status IN ('invited','active')",
    )
    .bind(couple_id)
    .bind(MAZE)
    .fetch_one(&mut *tx)
    .await?;
    if open > 0 {
        return Err(ApiError::conflict("match_in_progress"));
    }
    let row: (Uuid, String, Uuid, Value, i32) = sqlx::query_as(
        "INSERT INTO games (id, couple_id, kind, created_by, current_turn, state)
         VALUES ($1,$2,$3,$4,NULL,$5) RETURNING id, kind, created_by, state, version",
    )
    .bind(id)
    .bind(couple_id)
    .bind(MAZE)
    .bind(auth.user_id)
    .bind(&game_state)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    state.notify_partner(couple_id, auth.user_id, "game_invite", id.to_string());
    crate::house::room_game(state, couple_id, auth.user_id, id, "invited");
    Ok((
        StatusCode::CREATED,
        Json(json!({
            "id": row.0, "kind": row.1, "status": "invited", "created_by": row.2,
            "mine": true, "current_turn": Value::Null, "my_turn": false,
            "state": row.3, "version": row.4, "winner_id": Value::Null,
            "is_draw": false, "i_won": false, "partner_id": partner,
        })),
    ))
}

/// The map plus the current snapshot: what a phone needs to draw the board.
pub async fn session(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    let (status, creator, saved) = load_maze_row(&state, couple_id, id).await?;
    if status == "invited" {
        return Err(ApiError::conflict("not_accepted"));
    }
    if status == "finished" {
        let slot = if creator == auth.user_id { 0 } else { 1 };
        return Ok(Json(json!({
            "map": map_xml(map_for(map_id_from(&saved)).unwrap_or_else(default_map)),
            "snapshot": Value::Null,
            "saved": saved,
            "slot": slot,
        })));
    }
    let live = ensure_live(&state, couple_id, id).await?;
    let (snapshot, map, slot) = {
        let mut m = live.lock().map_err(|_| ApiError::internal())?;
        let slot = m.slot_of(auth.user_id);
        if let Some(slot) = slot {
            m.mark_present(slot);
        }
        (
            m.snapshot(),
            map_for(m.map_id).unwrap_or_else(default_map),
            slot,
        )
    };
    Ok(Json(json!({ "map": map_xml(map), "snapshot": snapshot, "slot": slot })))
}

/// Both phones come here. The second one starts the countdown.
pub async fn join(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    let (status, creator, saved) = load_maze_row(&state, couple_id, id).await?;
    if status == "invited" {
        return Err(ApiError::conflict("not_accepted"));
    }
    if status == "finished" {
        let slot = if creator == auth.user_id { 0 } else { 1 };
        return Ok(Json(json!({
            "map": map_xml(map_for(map_id_from(&saved)).unwrap_or_else(default_map)),
            "snapshot": Value::Null,
            "saved": saved,
            "slot": slot,
        })));
    }
    let live = ensure_live(&state, couple_id, id).await?;
    let (snapshot, map, slot) = {
        let mut m = live.lock().map_err(|_| ApiError::internal())?;
        let slot = m.slot_of(auth.user_id);
        if let Some(slot) = slot {
            m.mark_present(slot);
        }
        (
            m.snapshot(),
            map_for(m.map_id).unwrap_or_else(default_map),
            slot,
        )
    };
    crate::house::room_game(&state, couple_id, auth.user_id, id, "turn");
    Ok(Json(json!({ "map": map_xml(map), "snapshot": snapshot, "slot": slot })))
}

/// Wanted directions and ability triggers. Positions never come from here.
pub async fn input(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
    Json(body): Json<InputBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    if body.inputs.len() > 8 {
        return Err(ApiError::bad_request("too_many_inputs"));
    }
    state.rate_limit(&format!("maze-in:{}", auth.user_id), 900, 60)?;
    let live = state
        .maze
        .lock()
        .map_err(|_| ApiError::internal())?
        .get(&id)
        .cloned()
        .ok_or_else(|| ApiError::conflict("no_match"))?;
    {
        let mut m = live.lock().map_err(|_| ApiError::internal())?;
        // The game id gives the couple; the match's own slots decide whether
        // this caller is in it at all.
        if m.couple_id != couple_id || m.slot_of(auth.user_id).is_none() {
            return Err(ApiError::not_found());
        }
        m.apply(auth.user_id, &body.inputs);
    }
    Ok(Json(json!({ "ok": true })))
}

/// Heartbeat while the board is open: it drives the pause and the cleanup.
pub async fn beat(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    state.rate_limit(&format!("maze-beat:{}", auth.user_id), 180, 60)?;
    let live = state
        .maze
        .lock()
        .map_err(|_| ApiError::internal())?
        .get(&id)
        .cloned();
    if let Some(live) = live {
        if let Ok(mut m) = live.lock() {
            if m.couple_id == couple_id {
                if let Some(slot) = m.slot_of(auth.user_id) {
                    m.mark_beat(slot);
                }
            }
        }
    }
    Ok(Json(json!({ "ok": true })))
}

/// Leaving through the menu hands the match to the partner and stops the
/// engine. No coins change hands: game 20 pays nothing.
pub async fn resign(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    let (status, _creator, saved) = load_maze_row(&state, couple_id, id).await?;
    if status != "active" {
        return Err(ApiError::conflict("invalid_state"));
    }
    let partner = partner_id(&state, couple_id, auth.user_id).await?;
    let mut next = saved.clone();
    next["phase"] = json!("finished");
    next["resigned_by"] = json!(auth.user_id);
    let finished: Option<(Uuid, String, Value, i32)> = sqlx::query_as(
        "UPDATE games SET state=$2, status='finished', winner_id=$3, is_draw=false,
                current_turn=NULL, finished_at=now(), version=version+1, updated_at=now()
         WHERE id=$1 AND couple_id=$4
         RETURNING id, kind, state, version",
    )
    .bind(id)
    .bind(&next)
    .bind(partner)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    let Some(row) = finished else {
        return Err(ApiError::not_found());
    };
    if let Some(live) = state
        .maze
        .lock()
        .map_err(|_| ApiError::internal())?
        .remove(&id)
    {
        if let Ok(mut m) = live.lock() {
            m.phase = Phase::Finished;
            m.stop_in = 1;
        }
    }
    crate::house::room_game(&state, couple_id, auth.user_id, id, "finished");
    state.notify_partner(couple_id, auth.user_id, "game_finished", id.to_string());
    Ok(Json(json!({
        "id": row.0, "kind": row.1, "status": "finished", "mine": true,
        "current_turn": Value::Null, "my_turn": false, "state": row.2,
        "version": row.3, "winner_id": partner, "is_draw": false,
        "i_won": false,
    })))
}

/// The house was unlinked mid-match: stop its engine right away instead of
/// letting it tick against rows that are being deleted.
pub(crate) fn stop_couple(state: &AppState, couple_id: Uuid) {
    let Ok(mut registry) = state.maze.lock() else {
        return;
    };
    let ids: Vec<Uuid> = registry
        .iter()
        .filter_map(|(id, live)| {
            live.lock()
                .ok()
                .and_then(|m| (m.couple_id == couple_id).then_some(*id))
        })
        .collect();
    for id in ids {
        if let Some(live) = registry.remove(&id) {
            if let Ok(mut m) = live.lock() {
                m.aborted = true;
            }
        }
    }
}

/// The engine for one game, started on first use and shared after that.
async fn ensure_live(
    state: &AppState,
    couple_id: Uuid,
    id: Uuid,
) -> ApiResult<Arc<Mutex<Live>>> {
    if let Some(existing) = state
        .maze
        .lock()
        .map_err(|_| ApiError::internal())?
        .get(&id)
        .cloned()
    {
        return Ok(existing);
    }
    let (status, creator, saved) = load_maze_row(state, couple_id, id).await?;
    if status != "active" {
        return Err(ApiError::conflict("invalid_state"));
    }
    let partner = partner_id(state, couple_id, creator).await?;
    let live = Arc::new(Mutex::new(Live::new(
        id,
        couple_id,
        [creator, partner],
        map_id_from(&saved),
        creator_chaser_from(&saved),
    )));
    let chosen = {
        let mut registry = state.maze.lock().map_err(|_| ApiError::internal())?;
        registry.entry(id).or_insert_with(|| live.clone()).clone()
    };
    if Arc::ptr_eq(&chosen, &live) {
        spawn_engine(state.clone(), live.clone());
    }
    Ok(chosen)
}

fn spawn_engine(state: AppState, live: Arc<Mutex<Live>>) {
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_millis(TICK_MS));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
        loop {
            interval.tick().await;
            let step = match live.lock() {
                Ok(mut m) => m.tick(TICK_MS as i32),
                Err(_) => return,
            };
            for (player, text) in step.logs {
                log_turn(&state, step.game_id, step.couple_id, player, &text).await;
            }
            if let Some(next) = step.persist {
                write_state(&state, step.game_id, &next).await;
            }
            if let Some((winner, draw)) = step.finish {
                finish_row(&state, step.game_id, step.couple_id, winner, draw).await;
            }
            // Publish the terminal state after the row is finished in the
            // database, so a rematch tapped on the result screen never hits
            // an active row from the old match.
            if let Some(snapshot) = step.snapshot {
                broadcast(&state, step.couple_id, snapshot);
            }
            if step.stop {
                if let Ok(mut registry) = state.maze.lock() {
                    registry.remove(&step.game_id);
                }
                return;
            }
        }
    });
}

fn broadcast(state: &AppState, couple_id: Uuid, payload: Value) {
    let _ = state.room(couple_id).send(WsEnvelope {
        from: Uuid::nil(),
        msg: json!({ "type": "maze", "payload": payload }),
    });
}

async fn log_turn(state: &AppState, game_id: Uuid, couple_id: Uuid, player: Uuid, text: &str) {
    let _ = sqlx::query(
        "INSERT INTO game_turns (id, game_id, couple_id, player_id, seq, move)
         SELECT $1, $2, $3, $4, coalesce(max(seq),0)+1, jsonb_build_object('text', $5::text)
         FROM game_turns WHERE game_id = $2",
    )
    .bind(Uuid::new_v4())
    .bind(game_id)
    .bind(couple_id)
    .bind(player)
    .bind(text)
    .execute(&state.pool)
    .await;
}

async fn write_state(state: &AppState, game_id: Uuid, value: &Value) {
    let _ = sqlx::query(
        "UPDATE games SET state=$2, version=version+1, updated_at=now() WHERE id=$1",
    )
    .bind(game_id)
    .bind(value)
    .execute(&state.pool)
    .await;
}

async fn finish_row(
    state: &AppState,
    game_id: Uuid,
    couple_id: Uuid,
    winner: Option<Uuid>,
    draw: bool,
) {
    let live_state = state
        .maze
        .lock()
        .ok()
        .and_then(|r| r.get(&game_id).cloned());
    let saved = match live_state {
        Some(live) => live.lock().map(|m| m.state_json()).ok(),
        None => None,
    };
    let _ = sqlx::query(
        "UPDATE games SET status='finished', winner_id=$2, is_draw=$3,
                state=coalesce($4, state), current_turn=NULL, finished_at=now(),
                version=version+1, updated_at=now() WHERE id=$1",
    )
    .bind(game_id)
    .bind(winner)
    .bind(draw)
    .bind(saved)
    .execute(&state.pool)
    .await;
    crate::house::room_game(state, couple_id, Uuid::nil(), game_id, "finished");
    // Build spec: no economy reward rides on game 20.
}