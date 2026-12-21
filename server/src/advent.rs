//! The advent calendar, shared by the house. Door text lives in the app
//! (lib/seasonal.dart); the server keeps which doors are open and which
//! the two of you actually did, so both phones show the same calendar.
//!
//! GET  /v1/advent             this December's doors
//! POST /v1/advent/{day}/open  opens a door whose day has come
//! POST /v1/advent/{day}/done  marks it done (or not, with {"done":false})
use crate::error::{ApiError, ApiResult};
use crate::{AppState, AuthUser};
use axum::extract::{Path, State};
use axum::Json;
use chrono::Datelike;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

async fn doors_json(state: &AppState, couple_id: Uuid, me: Uuid, year: i32) -> ApiResult<Value> {
    let rows: Vec<(i32, Uuid, Option<Uuid>)> = sqlx::query_as(
        "SELECT day, opened_by, done_by FROM advent_doors
         WHERE couple_id = $1 AND year = $2 ORDER BY day",
    )
    .bind(couple_id)
    .bind(year)
    .fetch_all(&state.pool)
    .await?;
    let doors: Vec<Value> = rows
        .iter()
        .map(|(day, opened_by, done_by)| {
            json!({
                "day": day,
                "opened_by_me": *opened_by == me,
                "done": done_by.is_some(),
                "done_by_me": *done_by == Some(me),
            })
        })
        .collect();
    Ok(json!({ "year": year, "doors": doors }))
}

pub async fn get(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let today = auth.today(&state.config);
    Ok(Json(
        doors_json(&state, couple_id, auth.user_id, today.year()).await?,
    ))
}

/// The house's day decides, not the phone's: a door opens on its day in
/// December, and stays openable for the rest of the month.
fn check_day(state: &AppState, auth: &AuthUser, day: i32) -> ApiResult<i32> {
    let today = auth.today(&state.config);
    if !(1..=24).contains(&day) {
        return Err(ApiError::bad_request("invalid_day"));
    }
    if today.month() != 12 || day > today.day() as i32 {
        return Err(ApiError::forbidden("door_shut"));
    }
    Ok(today.year())
}

pub async fn open(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(day): Path<i32>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let year = check_day(&state, &auth, day)?;
    sqlx::query(
        "INSERT INTO advent_doors (couple_id, year, day, opened_by)
         VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING",
    )
    .bind(couple_id)
    .bind(year)
    .bind(day)
    .bind(auth.user_id)
    .execute(&state.pool)
    .await?;
    Ok(Json(
        doors_json(&state, couple_id, auth.user_id, year).await?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DoneBody {
    #[serde(default = "yes")]
    pub done: bool,
}

fn yes() -> bool {
    true
}

pub async fn done(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(day): Path<i32>,
    body: Option<Json<DoneBody>>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let year = check_day(&state, &auth, day)?;
    let done = body.map(|b| b.done).unwrap_or(true);
    // Doing a door you never opened opens it too.
    sqlx::query(
        "INSERT INTO advent_doors (couple_id, year, day, opened_by, done_by, done_at)
         VALUES ($1,$2,$3,$4,
                 CASE WHEN $5 THEN $4 END, CASE WHEN $5 THEN now() END)
         ON CONFLICT (couple_id, year, day) DO UPDATE SET
           done_by = CASE WHEN $5 THEN $4 END,
           done_at = CASE WHEN $5 THEN now() END",
    )
    .bind(couple_id)
    .bind(year)
    .bind(day)
    .bind(auth.user_id)
    .bind(done)
    .execute(&state.pool)
    .await?;
    Ok(Json(
        doors_json(&state, couple_id, auth.user_id, year).await?,
    ))
}
