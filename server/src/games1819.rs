//! Server-owned rules for Battleship and Guess Who. Public game state and
//! turn logs contain only facts both players may see; unrevealed choices stay
//! in `game_secrets` and are selected only for the authenticated owner.
use crate::error::{ApiError, ApiResult};
use crate::{AppState, AuthUser};
use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use chrono::{DateTime, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{AssertSqlSafe, Postgres, Transaction};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

pub const BATTLESHIP: &str = "battleship";
pub const GUESS_WHO: &str = "guess_who";
const MAX_MOVE_BYTES: usize = 8 * 1024;
const MAX_STATE_BYTES: usize = 32 * 1024;
const REVEAL_RESERVE_BYTES: usize = 2 * 1024;

pub fn is_kind(kind: &str) -> bool {
    matches!(kind, BATTLESHIP | GUESS_WHO)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SecretBody {
    pub secret: Value,
}

type GameRow = (
    Uuid,
    String,
    String,
    Uuid,
    Option<Uuid>,
    Value,
    i32,
    Option<Uuid>,
    bool,
    DateTime<Utc>,
    DateTime<Utc>,
    Option<DateTime<Utc>>,
);

const GAME_COLS: &str = "id, kind, status, created_by, current_turn, state, version, \
                         winner_id, is_draw, created_at, updated_at, finished_at";

fn game_json(r: &GameRow, me: Uuid) -> Value {
    json!({
        "id": r.0, "kind": r.1, "status": r.2, "created_by": r.3,
        "mine": r.3 == me, "current_turn": r.4,
        "my_turn": r.2 == "active" && r.4 == Some(me),
        "state": r.5, "version": r.6, "winner_id": r.7, "is_draw": r.8,
        "i_won": r.7 == Some(me), "created_at": r.9,
        "updated_at": r.10, "finished_at": r.11,
    })
}

pub(crate) async fn private_view(
    state: &AppState,
    couple_id: Uuid,
    id: Uuid,
    me: Uuid,
    mut out: Value,
) -> ApiResult<Value> {
    let secret: Option<Value> = sqlx::query_scalar(
        "SELECT secret FROM game_secrets WHERE game_id=$1 AND couple_id=$2 AND user_id=$3",
    )
    .bind(id)
    .bind(couple_id)
    .bind(me)
    .fetch_optional(&state.pool)
    .await?;
    out["my_secret"] = secret.unwrap_or(Value::Null);
    Ok(out)
}

async fn load_tx(
    tx: &mut Transaction<'_, Postgres>,
    couple_id: Uuid,
    id: Uuid,
) -> ApiResult<GameRow> {
    let row: Option<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {GAME_COLS} FROM games WHERE id=$1 AND couple_id=$2 FOR UPDATE"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&mut **tx)
    .await?;
    row.ok_or_else(ApiError::not_found)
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

fn invalid_state() -> ApiError {
    ApiError::conflict("invalid_state")
}

fn check_size(value: &Value, max: usize, code: &'static str) -> ApiResult<()> {
    if value.to_string().len() > max {
        return Err(ApiError::bad_request(code));
    }
    Ok(())
}

fn normalise_fleet(secret: &Value) -> ApiResult<Value> {
    let specs = [
        ("carrier", 5usize),
        ("battleship", 4),
        ("cruiser", 3),
        ("submarine", 3),
        ("destroyer", 2),
    ];
    let Some(raw_ships) = secret.get("ships").and_then(Value::as_array) else {
        return Err(ApiError::bad_request("invalid_fleet"));
    };
    if raw_ships.len() != specs.len() {
        return Err(ApiError::bad_request("invalid_fleet"));
    }
    let mut by_id = HashMap::new();
    for ship in raw_ships {
        let id = ship.get("id").and_then(Value::as_str)
            .ok_or_else(|| ApiError::bad_request("invalid_fleet"))?;
        if by_id.insert(id, ship).is_some() {
            return Err(ApiError::bad_request("invalid_fleet"));
        }
    }
    let mut occupied = HashSet::new();
    let mut ships = Vec::with_capacity(specs.len());
    for (id, length) in specs {
        let ship = by_id.get(id).ok_or_else(|| ApiError::bad_request("invalid_fleet"))?;
        let Some(raw_cells) = ship.get("cells").and_then(Value::as_array) else {
            return Err(ApiError::bad_request("invalid_fleet"));
        };
        if raw_cells.len() != length {
            return Err(ApiError::bad_request("invalid_fleet"));
        }
        let mut cells = Vec::with_capacity(length);
        for raw in raw_cells {
            let cell = raw.as_u64().filter(|n| *n < 100)
                .ok_or_else(|| ApiError::bad_request("invalid_fleet"))? as usize;
            if !occupied.insert(cell) {
                return Err(ApiError::bad_request("invalid_fleet"));
            }
            cells.push(cell);
        }
        cells.sort_unstable();
        let same_row = cells.iter().all(|c| c / 10 == cells[0] / 10)
            && cells.windows(2).all(|w| w[1] == w[0] + 1);
        let same_column = cells.iter().all(|c| c % 10 == cells[0] % 10)
            && cells.windows(2).all(|w| w[1] == w[0] + 10);
        if !same_row && !same_column {
            return Err(ApiError::bad_request("invalid_fleet"));
        }
        ships.push(json!({"id": id, "cells": cells}));
    }
    if by_id.len() != specs.len() {
        return Err(ApiError::bad_request("invalid_fleet"));
    }
    Ok(json!({"ships": ships}))
}

async fn normalise_secret(state: &AppState, kind: &str, secret: &Value) -> ApiResult<Value> {
    check_size(secret, 8 * 1024, "secret_too_large")?;
    match kind {
        BATTLESHIP => normalise_fleet(secret),
        GUESS_WHO => {
            let character = secret.get("character_id").and_then(Value::as_str)
                .ok_or_else(|| ApiError::bad_request("invalid_character"))?;
            let exists: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM gw_characters WHERE id=$1)",
            )
            .bind(character)
            .fetch_one(&state.pool)
            .await?;
            if !exists {
                return Err(ApiError::bad_request("invalid_character"));
            }
            Ok(json!({"character_id": character}))
        }
        _ => Err(ApiError::bad_request("invalid_kind")),
    }
}

/// Create a sealed game. The host has completed setup before sending the invite.
pub async fn create(
    state: &AppState,
    auth: &AuthUser,
    body: &crate::house::GameCreateBody,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let secret = body.secret.as_ref().ok_or_else(|| ApiError::bad_request("missing_secret"))?;
    let secret = normalise_secret(state, &body.kind, secret).await?;
    let partner = partner_id(state, couple_id, auth.user_id).await?;
    let id = Uuid::new_v4();
    let game_state = json!({
        "phase":"setup",
        "players":[auth.user_id, partner],
        "locked_players":[auth.user_id]
    });
    let mut tx = state.pool.begin().await?;
    let row: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "INSERT INTO games (id,couple_id,kind,created_by,current_turn,state)
         VALUES ($1,$2,$3,$4,NULL,$5) RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(&body.kind)
    .bind(auth.user_id)
    .bind(&game_state)
    .fetch_one(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO game_secrets (game_id,user_id,couple_id,secret,locked_at)
         VALUES ($1,$2,$3,$4,now())",
    )
    .bind(id)
    .bind(auth.user_id)
    .bind(couple_id)
    .bind(&secret)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    state.notify_partner(couple_id, auth.user_id, "game_invite", id.to_string());
    crate::house::room_game(state, couple_id, auth.user_id, id, "invited");
    let mut out = game_json(&row, auth.user_id);
    out["my_secret"] = secret;
    out["partner_id"] = json!(partner);
    Ok((StatusCode::CREATED, Json(out)))
}

/// Lock the accepting player's secret. The transaction makes the second lock
/// the starter and prevents duplicate setup submissions from advancing twice.
pub async fn lock_secret(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
    Json(body): Json<SecretBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    let kind: Option<String> = sqlx::query_scalar(
        "SELECT kind FROM games WHERE id=$1 AND couple_id=$2",
    )
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    let kind = kind.ok_or_else(ApiError::not_found)?;
    let secret = normalise_secret(&state, &kind, &body.secret).await?;
    let mut tx = state.pool.begin().await?;
    let row = load_tx(&mut tx, couple_id, id).await?;
    if row.1 != kind || !is_kind(&row.1) || row.2 != "active" || row.5["phase"] != "setup" {
        return Err(invalid_state());
    }
    let existing: Option<(Value, Option<DateTime<Utc>>)> = sqlx::query_as(
        "SELECT secret,locked_at FROM game_secrets WHERE game_id=$1 AND couple_id=$2 AND user_id=$3 FOR UPDATE",
    )
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((_secret, Some(_))) = existing {
        tx.commit().await?;
        return Ok(Json(private_view(&state, couple_id, id, auth.user_id, game_json(&row, auth.user_id)).await?));
    }
    sqlx::query(
        "INSERT INTO game_secrets (game_id,user_id,couple_id,secret,locked_at)
         VALUES ($1,$2,$3,$4,now())
         ON CONFLICT (game_id,user_id) DO UPDATE SET secret=EXCLUDED.secret,locked_at=now()",
    )
    .bind(id)
    .bind(auth.user_id)
    .bind(couple_id)
    .bind(&secret)
    .execute(&mut *tx)
    .await?;
    let locked: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM game_secrets WHERE game_id=$1 AND couple_id=$2 AND locked_at IS NOT NULL ORDER BY user_id",
    )
    .bind(id)
    .bind(couple_id)
    .fetch_all(&mut *tx)
    .await?;
    if locked.len() > 2 {
        return Err(ApiError::internal());
    }
    let mut public = row.5.clone();
    public["locked_players"] = json!(locked);
    let current_turn = if locked.len() == 2 {
        public["phase"] = json!(if row.1 == BATTLESHIP { "battle" } else { "play" });
        Some(auth.user_id)
    } else {
        None
    };
    let seq: i32 = sqlx::query_scalar(
        "SELECT coalesce(max(seq),0)+1 FROM game_turns WHERE game_id=$1",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    let text = if row.1 == BATTLESHIP { "Fleet deployed." } else { "Character picked." };
    sqlx::query(
        "INSERT INTO game_turns (id,game_id,couple_id,player_id,seq,move)
         VALUES ($1,$2,$3,$4,$5,$6)",
    )
    .bind(Uuid::new_v4())
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(seq)
    .bind(json!({"text":text,"action":"lock"}))
    .execute(&mut *tx)
    .await?;
    let updated: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE games SET state=$2,current_turn=$3,version=version+1,updated_at=now()
         WHERE id=$1 RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(&public)
    .bind(current_turn)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    state.notify_partner(couple_id, auth.user_id, "game_turn", id.to_string());
    crate::house::room_game(&state, couple_id, auth.user_id, id, "setup");
    Ok(Json(private_view(&state, couple_id, id, auth.user_id, game_json(&updated, auth.user_id)).await?))
}

pub async fn characters(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    auth.require_couple()?;
    let rows: Vec<(String,String,String,String,String,String,String,bool,bool,bool,String)> = sqlx::query_as(
        "SELECT id,name,gender,skin,hair,hair_colour,eyes,glasses,headwear,earrings,facial_hair
         FROM gw_characters ORDER BY sort",
    )
    .fetch_all(&state.pool)
    .await?;
    let characters: Vec<Value> = rows.iter().map(|r| json!({
        "id":r.0,"name":r.1,"gender":r.2,"skin":r.3,"hair":r.4,
        "hair_colour":r.5,"eyes":r.6,"glasses":r.7,"headwear":r.8,
        "earrings":r.9,"facial_hair":r.10,
    })).collect();
    Ok(Json(json!({"characters":characters})))
}

async fn secrets_tx(
    tx: &mut Transaction<'_, Postgres>,
    couple_id: Uuid,
    id: Uuid,
) -> ApiResult<Vec<(Uuid, Value)>> {
    Ok(sqlx::query_as(
        "SELECT user_id,secret FROM game_secrets WHERE game_id=$1 AND couple_id=$2 ORDER BY user_id",
    )
    .bind(id)
    .bind(couple_id)
    .fetch_all(&mut **tx)
    .await?)
}

fn add_reveal(public: &mut Value, kind: &str, secrets: &[(Uuid, Value)]) {
    let mut revealed = serde_json::Map::new();
    for (user, secret) in secrets {
        let value = if kind == BATTLESHIP {
            secret.get("ships").cloned().unwrap_or_else(|| json!([]))
        } else {
            secret.get("character_id").cloned().unwrap_or(Value::Null)
        };
        revealed.insert(user.to_string(), value);
    }
    public["phase"] = json!("reveal");
    public["revealed"] = Value::Object(revealed);
}

fn cell_hit(secret: &Value, cell: usize) -> bool {
    secret.get("ships").and_then(Value::as_array).is_some_and(|ships| {
        ships.iter().any(|ship| {
            ship.get("cells").and_then(Value::as_array).is_some_and(|cells| {
                cells.iter().any(|v| v.as_u64() == Some(cell as u64))
            })
        })
    })
}

fn all_sunk(secret: &Value, shots: &[Value], player: usize) -> bool {
    secret.get("ships").and_then(Value::as_array).is_some_and(|ships| {
        ships.iter().all(|ship| {
            ship.get("cells").and_then(Value::as_array).is_some_and(|cells| {
                cells.iter().all(|cell| {
                    let cell = cell.as_u64();
                    shots.iter().any(|shot| {
                        shot.get("by").and_then(Value::as_u64) == Some(player as u64)
                            && shot.get("cell").and_then(Value::as_u64) == cell
                            && shot.get("hit").and_then(Value::as_bool) == Some(true)
                    })
                })
            })
        })
    })
}

fn guess_answer(secret: &Value, trait_name: &str, value: &Value) -> bool {
    secret.get("character").and_then(Value::as_object).is_some_and(|character| {
        character.get(trait_name).is_some_and(|actual| actual == value)
    })
}

fn valid_question(trait_name: &str, value: &Value) -> bool {
    let allowed: &[&str] = match trait_name {
        "gender" => &["female", "male"],
        "skin" => &["light", "medium", "dark", "deep"],
        "hair" => &["long", "short", "curly", "bun", "bald"],
        "hair_colour" => &["black", "brown", "blond", "grey", "red"],
        "eyes" => &["blue", "green", "brown", "black"],
        "facial_hair" => &["none", "moustache", "beard"],
        "glasses" | "headwear" | "earrings" => {
            return value.is_boolean();
        }
        _ => return false,
    };
    value.as_str().is_some_and(|v| allowed.contains(&v))
}

async fn record_turn(
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    couple_id: Uuid,
    player: Uuid,
    movement: &Value,
) -> ApiResult<i32> {
    let seq: i32 = sqlx::query_scalar(
        "SELECT coalesce(max(seq),0)+1 FROM game_turns WHERE game_id=$1",
    )
    .bind(id)
    .fetch_one(&mut **tx)
    .await?;
    sqlx::query(
        "INSERT INTO game_turns (id,game_id,couple_id,player_id,seq,move)
         VALUES ($1,$2,$3,$4,$5,$6)",
    )
    .bind(Uuid::new_v4())
    .bind(id)
    .bind(couple_id)
    .bind(player)
    .bind(seq)
    .bind(movement)
    .execute(&mut **tx)
    .await?;
    Ok(seq)
}

async fn finish_rewards(
    state: &AppState,
    auth: &AuthUser,
    couple_id: Uuid,
    id: Uuid,
    kind: &str,
    winner: Option<Uuid>,
    natural: bool,
) -> ApiResult<()> {
    let users = crate::economy::members(state, couple_id).await?;
    let duration: i64 = sqlx::query_scalar(
        "SELECT EXTRACT(EPOCH FROM (now()-created_at))::bigint FROM games WHERE id=$1",
    )
    .bind(id)
    .fetch_one(&state.pool)
    .await?;
    let turns: i64 = sqlx::query_scalar("SELECT count(*) FROM game_turns WHERE game_id=$1")
        .bind(id)
        .fetch_one(&state.pool)
        .await?;
    crate::economy::award_game(
        state,
        couple_id,
        id,
        kind,
        winner,
        natural,
        turns,
        duration,
        &users,
        auth.today(&state.config),
    )
    .await
}

pub async fn turn(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
    Json(body): Json<crate::house::GameTurnBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    check_size(&body.mv, MAX_MOVE_BYTES, "move_too_large")?;
    let partner = partner_id(&state, couple_id, auth.user_id).await?;
    let mut tx = state.pool.begin().await?;
    let row = load_tx(&mut tx, couple_id, id).await?;
    if !is_kind(&row.1) || row.2 != "active" || body.expected_version != row.6 {
        return Err(if body.expected_version != row.6 {
            ApiError::conflict("version_conflict")
        } else {
            invalid_state()
        });
    }
    if row.4 != Some(auth.user_id) {
        return Err(ApiError::conflict("not_your_turn"));
    }
    let mut public = row.5.clone();
    let actor_slot = if auth.user_id == row.3 { 0usize } else { 1usize };
    let mut winner = None;
    let mut finished = false;
    let movement;
    if row.1 == BATTLESHIP {
        if public["phase"] != "battle" {
            return Err(invalid_state());
        }
        if body.mv.get("type").and_then(Value::as_str) != Some("fire") {
            return Err(ApiError::bad_request("invalid_move"));
        }
        let cell = body.mv.get("cell").and_then(Value::as_u64).filter(|v| *v < 100)
            .ok_or_else(|| ApiError::bad_request("invalid_move"))? as usize;
        let mut shots = public.get("shots").and_then(Value::as_array).cloned().unwrap_or_default();
        if shots.iter().any(|shot| {
            shot.get("by").and_then(Value::as_u64) == Some(actor_slot as u64)
                && shot.get("cell").and_then(Value::as_u64) == Some(cell as u64)
        }) {
            return Err(ApiError::conflict("already_fired"));
        }
        let enemy_secret: Value = sqlx::query_scalar(
            "SELECT secret FROM game_secrets WHERE game_id=$1 AND couple_id=$2 AND user_id=$3 AND locked_at IS NOT NULL",
        )
        .bind(id)
        .bind(couple_id)
        .bind(partner)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| ApiError::conflict("setup_incomplete"))?;
        let hit = cell_hit(&enemy_secret, cell);
        shots.push(json!({"by":actor_slot,"cell":cell,"hit":hit}));
        let text = format!("Fired at {}{}: {}.", (b'A' + (cell % 10) as u8) as char, cell / 10 + 1, if hit { "hit" } else { "miss" });
        movement = json!({"type":"fire","cell":cell,"hit":hit,"text":text});
        public["shots"] = json!(shots);
        if all_sunk(&enemy_secret, &shots, actor_slot) {
            winner = Some(auth.user_id);
            finished = true;
        }
    } else {
        if public["phase"] != "play" {
            return Err(invalid_state());
        }
        let target_secret: Value = sqlx::query_scalar(
            "SELECT secret FROM game_secrets WHERE game_id=$1 AND couple_id=$2 AND user_id=$3 AND locked_at IS NOT NULL",
        )
        .bind(id)
        .bind(couple_id)
        .bind(partner)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| ApiError::conflict("setup_incomplete"))?;
        match body.mv.get("type").and_then(Value::as_str) {
            Some("ask") => {
                let trait_name = body.mv.get("trait").and_then(Value::as_str)
                    .ok_or_else(|| ApiError::bad_request("invalid_question"))?;
                let value = body.mv.get("value").ok_or_else(|| ApiError::bad_request("invalid_question"))?;
                if !valid_question(trait_name, value) {
                    return Err(ApiError::bad_request("invalid_question"));
                }
                let character = character_traits(&mut tx, &target_secret).await?;
                let answer = guess_answer(&json!({"character":character}), trait_name, value);
                let shown = value.as_str().map(str::to_owned).unwrap_or_else(|| if value.as_bool().unwrap_or(false) { "yes".into() } else { "no".into() });
                let text = format!("Asked about {trait_name}: {shown}. Answer: {}.", if answer { "yes" } else { "no" });
                movement = json!({"type":"ask","player":actor_slot,"trait":trait_name,"value":value,"answer":answer,"text":text});
                // The line above already says this in game_turns; state carries
                // only what the board reads back, so a long game stays inside
                // MAX_STATE_BYTES.
                let mut actions = public.get("actions").and_then(Value::as_array).cloned().unwrap_or_default();
                actions.push(json!({"type":"ask","player":actor_slot,"trait":trait_name,"value":value,"answer":answer}));
                public["actions"] = json!(actions);
            }
            Some("guess") => {
                let character_id = body.mv.get("character_id").and_then(Value::as_str)
                    .ok_or_else(|| ApiError::bad_request("invalid_guess"))?;
                let exists: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM gw_characters WHERE id=$1)")
                    .bind(character_id)
                    .fetch_one(&mut *tx)
                    .await?;
                if !exists {
                    return Err(ApiError::bad_request("invalid_guess"));
                }
                let correct = target_secret.get("character_id").and_then(Value::as_str) == Some(character_id);
                winner = Some(if correct { auth.user_id } else { partner });
                finished = true;
                movement = json!({
                    "type":"guess","player":actor_slot,"character_id":character_id,"correct":correct,
                    "text":if correct { "Correct guess." } else { "Incorrect guess." }
                });
                let mut actions = public.get("actions").and_then(Value::as_array).cloned().unwrap_or_default();
                actions.push(json!({"type":"guess","player":actor_slot,"character_id":character_id,"correct":correct}));
                public["actions"] = json!(actions);
            }
            _ => return Err(ApiError::bad_request("invalid_move")),
        }
    }
    let seq = record_turn(&mut tx, id, couple_id, auth.user_id, &movement).await?;
    if finished {
        let secrets = secrets_tx(&mut tx, couple_id, id).await?;
        if secrets.len() == 2 {
            add_reveal(&mut public, &row.1, &secrets);
        } else {
            public["phase"] = json!("finished");
        }
        sqlx::query(
            "DELETE FROM game_secrets WHERE game_id=$1 AND couple_id=$2",
        )
        .bind(id)
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    }
    let max_state = if finished {
        MAX_STATE_BYTES
    } else {
        MAX_STATE_BYTES - REVEAL_RESERVE_BYTES
    };
    check_size(&public, max_state, "state_too_large")?;
    let next_turn = if finished { None } else { Some(partner) };
    let updated: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE games SET state=$2,current_turn=$3,status=$4,winner_id=$5,
             finished_at=CASE WHEN $4='finished' THEN now() ELSE finished_at END,
             version=version+1,updated_at=now() WHERE id=$1 RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(&public)
    .bind(next_turn)
    .bind(if finished { "finished" } else { "active" })
    .bind(winner)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    state.notify_partner(couple_id, auth.user_id, if finished { "game_finished" } else { "game_turn" }, id.to_string());
    crate::house::room_game(&state, couple_id, auth.user_id, id, if finished { "finished" } else { "turn" });
    if finished {
        finish_rewards(&state, &auth, couple_id, id, &row.1, winner, true).await?;
    }
    let mut out = private_view(&state, couple_id, id, auth.user_id, game_json(&updated, auth.user_id)).await?;
    out["seq"] = json!(seq);
    Ok(Json(out))
}

async fn character_traits(
    tx: &mut Transaction<'_, Postgres>,
    secret: &Value,
) -> ApiResult<Value> {
    let character_id = secret.get("character_id").and_then(Value::as_str)
        .ok_or_else(|| ApiError::internal())?;
    let row: Option<(String,String,String,String,String,String,String,bool,bool,bool,String)> = sqlx::query_as(
        "SELECT id,name,gender,skin,hair,hair_colour,eyes,glasses,headwear,earrings,facial_hair
         FROM gw_characters WHERE id=$1",
    )
    .bind(character_id)
    .fetch_optional(&mut **tx)
    .await?;
    let Some((_,name,gender,skin,hair,hair_colour,eyes,glasses,headwear,earrings,facial_hair)) = row else {
        return Err(ApiError::internal());
    };
    Ok(json!({
        "name":name,"gender":gender,"skin":skin,"hair":hair,
        "hair_colour":hair_colour,"eyes":eyes,"glasses":glasses,
        "headwear":headwear,"earrings":earrings,"facial_hair":facial_hair,
    }))
}

pub async fn resign(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = raw_id.parse().map_err(|_| ApiError::not_found())?;
    let partner = partner_id(&state, couple_id, auth.user_id).await?;
    let mut tx = state.pool.begin().await?;
    let row = load_tx(&mut tx, couple_id, id).await?;
    if !is_kind(&row.1) || row.2 != "active" {
        return Err(invalid_state());
    }
    let mut public = row.5.clone();
    let secrets = secrets_tx(&mut tx, couple_id, id).await?;
    if secrets.len() == 2 {
        add_reveal(&mut public, &row.1, &secrets);
    } else {
        public["phase"] = json!("finished");
    }
    check_size(&public, MAX_STATE_BYTES, "state_too_large")?;
    sqlx::query("DELETE FROM game_secrets WHERE game_id=$1 AND couple_id=$2")
        .bind(id)
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    let updated: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE games SET state=$2,status='finished',winner_id=$3,is_draw=false,
             current_turn=NULL,finished_at=now(),version=version+1,updated_at=now()
         WHERE id=$1 RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(&public)
    .bind(partner)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    state.notify_partner(couple_id, auth.user_id, "game_finished", id.to_string());
    crate::house::room_game(&state, couple_id, auth.user_id, id, "finished");
    finish_rewards(&state, &auth, couple_id, id, &row.1, None, false).await?;
    Ok(Json(private_view(&state, couple_id, id, auth.user_id, game_json(&updated, auth.user_id)).await?))
}
