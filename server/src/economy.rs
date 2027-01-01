//! Coins economy: coin ledger, affection XP, server-owned config,
//! shop, ownership, promises and the reconciler loop.
//!
//! Rules that hold everywhere here:
//! - Balance is SUM(coin_ledger.delta); never a mutable balance column.
//! - Every earn/spend/refund carries an idempotency key unique per
//!   recipient (user id or 'house'), so dual-partner rewards are two rows
//!   and replays change nothing.
//! - Purchases, jar moves and promise actions record their response in
//!   economy_requests, so a retried request returns the original response
//!   without creating ownership rows or promises again.
//! - Days are the couple's timezone day (AuthUser::today), never server
//!   time; daily caps count rows, not amounts.
//! - GET handlers never write. Weekly goal awards run on qualifying writes
//!   and from the hourly reconciler.
use crate::error::{ApiError, ApiResult};
use crate::{streak, AppState, AuthUser};
use axum::extract::{Path, State};
use axum::Json;
use chrono::{DateTime, Datelike, Duration, NaiveDate, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{Postgres, Transaction};
use std::collections::HashMap;
use uuid::Uuid;

// ---------- config ----------

#[derive(Clone, Debug)]
pub struct EconomyConfig {
    pub earn: HashMap<String, i64>,
    pub xp: HashMap<String, i64>,
    pub caps: HashMap<String, i64>,
    pub weekly_target: i64,
    pub milestones: Vec<i32>,
    pub promise_expiry_days: i64,
    pub game_min_turns: i64,
    pub game_min_seconds: i64,
    pub game_idle_days: i64,
    pub live_game_kinds: Vec<String>,
    pub custom_reward_max: i64,
}

fn defaults() -> EconomyConfig {
    let mut earn = HashMap::new();
    for (k, v) in [
        ("daily_spark", 20),
        ("note", 5),
        ("drawing", 5),
        ("plan_done", 10),
        ("memory", 5),
        ("weekly_goal", 60),
        ("streak_milestone", 25),
        ("arcade_play", 10),
        ("arcade_win", 5),
    ] {
        earn.insert(k.to_string(), v);
    }
    let mut xp = HashMap::new();
    for (k, v) in [
        ("daily_spark", 10),
        ("note", 5),
        ("drawing", 5),
        ("plan_done", 5),
        ("memory", 5),
        ("weekly_goal", 30),
        ("streak_milestone", 25),
        ("arcade_play", 5),
        ("arcade_win", 5),
        ("gift_sent", 10),
    ] {
        xp.insert(k.to_string(), v);
    }
    let mut caps = HashMap::new();
    for (k, v) in [
        ("note", 2),
        ("drawing", 2),
        ("plan_done", 3),
        ("memory", 2),
        ("arcade_play", 3),
        ("gift_sent", 5),
    ] {
        caps.insert(k.to_string(), v);
    }
    EconomyConfig {
        earn,
        xp,
        caps,
        weekly_target: 3,
        milestones: vec![7, 14, 30, 60, 100, 365],
        promise_expiry_days: 14,
        game_min_turns: 2,
        game_min_seconds: 90,
        game_idle_days: 7,
        live_game_kinds: vec!["sling_puck".into(), "table_tennis".into()],
        custom_reward_max: 1000,
    }
}

fn map_i64(v: Option<&Value>) -> HashMap<String, i64> {
    v.and_then(|v| v.as_object())
        .map(|o| {
            o.iter()
                .filter_map(|(k, val)| val.as_i64().map(|n| (k.clone(), n)))
                .collect()
        })
        .unwrap_or_default()
}

fn num(v: Option<&Value>, default: i64) -> i64 {
    v.and_then(|v| v.as_i64()).unwrap_or(default)
}

pub async fn load_config(state: &AppState) -> ApiResult<EconomyConfig> {
    let mut cfg = defaults();
    let rows: Vec<(String, Value)> = sqlx::query_as("SELECT key, value FROM eco_config")
        .fetch_all(&state.pool)
        .await?;
    let map: HashMap<String, Value> = rows.into_iter().collect();
    cfg.earn.extend(map_i64(map.get("earn")));
    cfg.xp.extend(map_i64(map.get("xp")));
    cfg.caps.extend(map_i64(map.get("daily_caps")));
    cfg.weekly_target = map
        .get("weekly_goal")
        .and_then(|v| v.get("target"))
        .and_then(|v| v.as_i64())
        .unwrap_or(cfg.weekly_target);
    if let Some(arr) = map.get("streak_milestones").and_then(|v| v.as_array()) {
        cfg.milestones = arr
            .iter()
            .filter_map(|v| v.as_i64())
            .map(|v| v as i32)
            .collect();
    }
    cfg.promise_expiry_days = num(map.get("promise_expiry_days"), cfg.promise_expiry_days);
    cfg.game_min_turns = num(map.get("game_min_turns"), cfg.game_min_turns);
    cfg.game_min_seconds = num(map.get("game_min_seconds"), cfg.game_min_seconds);
    cfg.game_idle_days = num(map.get("game_idle_days"), cfg.game_idle_days);
    if let Some(arr) = map.get("live_game_kinds").and_then(|v| v.as_array()) {
        cfg.live_game_kinds = arr
            .iter()
            .filter_map(|v| v.as_str().map(|s| s.to_string()))
            .collect();
    }
    cfg.custom_reward_max = num(map.get("custom_reward_max"), cfg.custom_reward_max);
    Ok(cfg)
}

fn earn_of(cfg: &EconomyConfig, reason: &str) -> i64 {
    cfg.earn.get(reason).copied().unwrap_or(0)
}

fn xp_of(cfg: &EconomyConfig, reason: &str) -> i64 {
    cfg.xp.get(reason).copied().unwrap_or(0)
}

// ---------- levels ----------
//
// Level 1 starts at 0 XP. Level n costs 100 + 25*(n-1) to complete, so the
// cumulative XP to reach level n is T(n) = sum_{k=1..n-1} (100 + 25*(k-1)):
// T(1)=0, T(2)=100, T(3)=225, T(4)=375, T(5)=550, ...

pub fn xp_for_level(level: i64) -> i64 {
    let n = level.max(1) - 1;
    100 * n + 25 * n * (n - 1) / 2
}

fn title_for(level: i64) -> &'static str {
    match level {
        ..=4 => "New Nest",
        5..=9 => "Steady Feather",
        10..=14 => "Heart Flock",
        15..=19 => "Golden Wing",
        _ => "House Legend",
    }
}

pub fn level_for(total_xp: i64) -> Value {
    let mut level = 1i64;
    while total_xp >= xp_for_level(level + 1) {
        level += 1;
    }
    let base = xp_for_level(level);
    let next_at = xp_for_level(level + 1);
    json!({
        "level": level,
        "total_xp": total_xp,
        "into_level": total_xp - base,
        "xp_for_next": next_at - base,
        "title": title_for(level),
    })
}

// ---------- shared plumbing ----------

pub fn valid_idem(s: &str) -> bool {
    (8..=120).contains(&s.len())
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == ':')
}

async fn lock_couple(tx: &mut Transaction<'_, Postgres>, couple_id: Uuid) -> ApiResult<()> {
    sqlx::query("SELECT id FROM couples WHERE id = $1 FOR UPDATE")
        .bind(couple_id)
        .fetch_one(&mut **tx)
        .await?;
    Ok(())
}

pub async fn members(state: &AppState, couple_id: Uuid) -> ApiResult<Vec<Uuid>> {
    let rows: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM couple_members WHERE couple_id = $1 ORDER BY joined_at, user_id",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await?;
    Ok(rows)
}

pub async fn partner_user(state: &AppState, couple_id: Uuid, me: Uuid) -> ApiResult<Option<Uuid>> {
    let row: Option<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM couple_members WHERE couple_id = $1 AND user_id <> $2 LIMIT 1",
    )
    .bind(couple_id)
    .bind(me)
    .fetch_optional(&state.pool)
    .await?;
    Ok(row)
}

#[allow(clippy::too_many_arguments)]
async fn insert_ledger(
    tx: &mut Transaction<'_, Postgres>,
    couple_id: Uuid,
    wallet: &str,
    user_id: Option<Uuid>,
    delta: i64,
    kind: &str,
    reason: &str,
    idem_key: &str,
    ref_id: Option<Uuid>,
    day: NaiveDate,
) -> ApiResult<bool> {
    let recipient_key = match user_id {
        Some(u) => u.to_string(),
        None => "house".to_string(),
    };
    let res = sqlx::query(
        "INSERT INTO coin_ledger
            (id, couple_id, wallet, user_id, recipient_key, delta, base_delta,
             multiplier, kind, reason, idem_key, ref_id, day)
         VALUES ($1,$2,$3,$4,$5,$6,$6,1.00,$7,$8,$9,$10,$11)
         ON CONFLICT (couple_id, recipient_key, idem_key) DO NOTHING",
    )
    .bind(Uuid::new_v4())
    .bind(couple_id)
    .bind(wallet)
    .bind(user_id)
    .bind(&recipient_key)
    .bind(delta)
    .bind(kind)
    .bind(reason)
    .bind(idem_key)
    .bind(ref_id)
    .bind(day)
    .execute(&mut **tx)
    .await?;
    Ok(res.rows_affected() == 1)
}

#[allow(clippy::too_many_arguments)]
async fn insert_xp(
    tx: &mut Transaction<'_, Postgres>,
    couple_id: Uuid,
    user_id: Uuid,
    points: i64,
    reason: &str,
    idem_key: &str,
    day: NaiveDate,
) -> ApiResult<bool> {
    let res = sqlx::query(
        "INSERT INTO affection_xp
            (id, couple_id, user_id, points, base_points, multiplier, reason, idem_key, day)
         VALUES ($1,$2,$3,$4,$4,1.00,$5,$6,$7)
         ON CONFLICT (couple_id, user_id, idem_key) DO NOTHING",
    )
    .bind(Uuid::new_v4())
    .bind(couple_id)
    .bind(user_id)
    .bind(points)
    .bind(reason)
    .bind(idem_key)
    .bind(day)
    .execute(&mut **tx)
    .await?;
    Ok(res.rows_affected() == 1)
}

async fn wallet_balance_tx(
    tx: &mut Transaction<'_, Postgres>,
    couple_id: Uuid,
    wallet: &str,
    user_id: Option<Uuid>,
) -> ApiResult<i64> {
    let total: i64 = match (wallet, user_id) {
        ("house", None) => {
            sqlx::query_scalar(
                "SELECT coalesce(sum(delta), 0)::bigint FROM coin_ledger
                 WHERE couple_id = $1 AND wallet = 'house'",
            )
            .bind(couple_id)
            .fetch_one(&mut **tx)
            .await?
        }
        ("personal", Some(u)) => {
            sqlx::query_scalar(
                "SELECT coalesce(sum(delta), 0)::bigint FROM coin_ledger
                 WHERE couple_id = $1 AND wallet = 'personal' AND user_id = $2",
            )
            .bind(couple_id)
            .bind(u)
            .fetch_one(&mut **tx)
            .await?
        }
        _ => return Err(ApiError::bad_request("invalid_wallet")),
    };
    Ok(total)
}

pub async fn balance(
    state: &AppState,
    couple_id: Uuid,
    wallet: &str,
    user_id: Option<Uuid>,
) -> ApiResult<i64> {
    let mut tx = state.pool.begin().await?;
    let total = wallet_balance_tx(&mut tx, couple_id, wallet, user_id).await?;
    tx.commit().await?;
    Ok(total)
}

async fn xp_total(state: &AppState, couple_id: Uuid, user_id: Uuid) -> ApiResult<i64> {
    let total: i64 = sqlx::query_scalar(
        "SELECT coalesce(sum(points), 0)::bigint FROM affection_xp
         WHERE couple_id = $1 AND user_id = $2",
    )
    .bind(couple_id)
    .bind(user_id)
    .fetch_one(&state.pool)
    .await?;
    Ok(total)
}

async fn house_xp_total(state: &AppState, couple_id: Uuid) -> ApiResult<i64> {
    let total: i64 = sqlx::query_scalar(
        "SELECT coalesce(sum(points), 0)::bigint FROM affection_xp WHERE couple_id = $1",
    )
    .bind(couple_id)
    .fetch_one(&state.pool)
    .await?;
    Ok(total)
}

/// One idempotent reward: coins and/or XP to one recipient for one reason.
/// Returns true when this call actually granted something new.
#[allow(clippy::too_many_arguments)] // each argument is a distinct ledger column
pub async fn earn(
    state: &AppState,
    couple_id: Uuid,
    user_id: Uuid,
    day: NaiveDate,
    reason: &str,
    suffix: &str,
    coins: i64,
    xp: i64,
) -> ApiResult<bool> {
    if coins <= 0 && xp <= 0 {
        return Ok(false);
    }
    let cfg = load_config(state).await?;
    let idem = format!("{reason}:{suffix}");
    let recipient_key = user_id.to_string();
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, couple_id).await?;

    // Replay check: the exact key already exists.
    let exists: bool = if coins > 0 {
        sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM coin_ledger
             WHERE couple_id = $1 AND recipient_key = $2 AND idem_key = $3)",
        )
        .bind(couple_id)
        .bind(&recipient_key)
        .bind(&idem)
        .fetch_one(&mut *tx)
        .await?
    } else {
        sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM affection_xp
             WHERE couple_id = $1 AND user_id = $2 AND idem_key = $3)",
        )
        .bind(couple_id)
        .bind(user_id)
        .bind(&idem)
        .fetch_one(&mut *tx)
        .await?
    };
    if exists {
        tx.commit().await?;
        return Ok(false);
    }

    // Daily cap per reason, counted in rows on the couple day.
    if let Some(cap) = cfg.caps.get(reason).copied() {
        let used: i64 = if coins > 0 {
            sqlx::query_scalar(
                "SELECT count(*) FROM coin_ledger
                 WHERE couple_id = $1 AND user_id = $2 AND reason = $3
                   AND day = $4 AND kind = 'earn'",
            )
            .bind(couple_id)
            .bind(user_id)
            .bind(reason)
            .bind(day)
            .fetch_one(&mut *tx)
            .await?
        } else {
            sqlx::query_scalar(
                "SELECT count(*) FROM affection_xp
                 WHERE couple_id = $1 AND user_id = $2 AND reason = $3 AND day = $4",
            )
            .bind(couple_id)
            .bind(user_id)
            .bind(reason)
            .bind(day)
            .fetch_one(&mut *tx)
            .await?
        };
        if used >= cap {
            tx.commit().await?;
            return Ok(false);
        }
    }

    let mut granted = false;
    if coins > 0 {
        granted |= insert_ledger(
            &mut tx,
            couple_id,
            "personal",
            Some(user_id),
            coins,
            "earn",
            reason,
            &idem,
            None,
            day,
        )
        .await?;
    }
    if xp > 0 {
        granted |= insert_xp(&mut tx, couple_id, user_id, xp, reason, &idem, day).await?;
    }
    tx.commit().await?;
    Ok(granted)
}

/// XP-only reward inside the caller's transaction (the gift sender):
/// idempotent by key and held to the reason's daily cap like any earning.
#[allow(clippy::too_many_arguments)] // each argument is a distinct ledger column
async fn insert_capped_xp(
    tx: &mut Transaction<'_, Postgres>,
    cfg: &EconomyConfig,
    couple_id: Uuid,
    user_id: Uuid,
    xp: i64,
    reason: &str,
    idem_key: &str,
    day: NaiveDate,
) -> ApiResult<bool> {
    if xp <= 0 {
        return Ok(false);
    }
    if let Some(cap) = cfg.caps.get(reason).copied() {
        let used: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM affection_xp
             WHERE couple_id = $1 AND user_id = $2 AND reason = $3 AND day = $4",
        )
        .bind(couple_id)
        .bind(user_id)
        .bind(reason)
        .bind(day)
        .fetch_one(&mut **tx)
        .await?;
        if used >= cap {
            return Ok(false);
        }
    }
    insert_xp(tx, couple_id, user_id, xp, reason, idem_key, day).await
}

// ---------- weekly goal ----------

fn monday_of(day: NaiveDate) -> NaiveDate {
    day - Duration::days(day.weekday().num_days_from_monday() as i64)
}

async fn couple_timezones(
    state: &AppState,
    couple_id: Uuid,
) -> ApiResult<(Option<String>, Option<String>)> {
    let rows: Vec<Option<String>> = sqlx::query_scalar(
        "SELECT u.timezone FROM couple_members m JOIN users u ON u.id = m.user_id
         WHERE m.couple_id = $1 ORDER BY m.joined_at, u.id LIMIT 2",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await?;
    Ok((
        rows.first().cloned().flatten(),
        rows.get(1).cloned().flatten(),
    ))
}

async fn weekly_progress(
    state: &AppState,
    couple_id: Uuid,
    week_start: NaiveDate,
    day: NaiveDate,
    tz_a: Option<&str>,
    tz_b: Option<&str>,
) -> ApiResult<i64> {
    let start_utc: DateTime<Utc> = streak::couple_day_start_utc(
        tz_a,
        tz_b,
        state.config.streak_utc_offset_minutes,
        week_start,
    );
    let sparks: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM (
            SELECT day FROM spark_answers
            WHERE couple_id = $1 AND day BETWEEN $2 AND $3
            GROUP BY day HAVING count(DISTINCT user_id) >= 2
         ) d",
    )
    .bind(couple_id)
    .bind(week_start)
    .bind(day)
    .fetch_one(&state.pool)
    .await?;
    let notes: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM love_notes WHERE couple_id = $1 AND created_at >= $2",
    )
    .bind(couple_id)
    .bind(start_utc)
    .fetch_one(&state.pool)
    .await?;
    let drawings: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM drawings WHERE couple_id = $1 AND created_at >= $2",
    )
    .bind(couple_id)
    .bind(start_utc)
    .fetch_one(&state.pool)
    .await?;
    let plans: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM plans
         WHERE couple_id = $1 AND status = 'done' AND updated_at >= $2",
    )
    .bind(couple_id)
    .bind(start_utc)
    .fetch_one(&state.pool)
    .await?;
    let memories: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM memories WHERE couple_id = $1 AND created_at >= $2",
    )
    .bind(couple_id)
    .bind(start_utc)
    .fetch_one(&state.pool)
    .await?;
    Ok(sparks + notes + drawings + plans + memories)
}

/// Award the weekly goal to both partners when the week's shared actions
/// reached the target. Safe to call often: the ledger key includes the
/// week start, so it pays at most once per house per week.
pub async fn evaluate_weekly_house(
    state: &AppState,
    couple_id: Uuid,
    day: NaiveDate,
) -> ApiResult<bool> {
    let cfg = load_config(state).await?;
    let week_start = monday_of(day);
    let (tz_a, tz_b) = couple_timezones(state, couple_id).await?;
    let count = weekly_progress(
        state,
        couple_id,
        week_start,
        day,
        tz_a.as_deref(),
        tz_b.as_deref(),
    )
    .await?;
    if count < cfg.weekly_target {
        return Ok(false);
    }
    let coins = earn_of(&cfg, "weekly_goal");
    let xp = xp_of(&cfg, "weekly_goal");
    let mut granted = false;
    for u in members(state, couple_id).await? {
        granted |= earn(
            state,
            couple_id,
            u,
            day,
            "weekly_goal",
            &week_start.to_string(),
            coins,
            xp,
        )
        .await?;
    }
    Ok(granted)
}

// ---------- earning hooks ----------

/// Both partners answered today's Spark: pay the shared daily reward, then
/// check streak milestones and the weekly goal.
pub async fn on_spark_answered(state: &AppState, couple_id: Uuid, day: NaiveDate) -> ApiResult<()> {
    let both: i64 = sqlx::query_scalar(
        "SELECT count(DISTINCT user_id) FROM spark_answers
         WHERE couple_id = $1 AND day = $2",
    )
    .bind(couple_id)
    .bind(day)
    .fetch_one(&state.pool)
    .await?;
    if both < 2 {
        return Ok(());
    }
    let cfg = load_config(state).await?;
    let coins = earn_of(&cfg, "daily_spark");
    let xp = xp_of(&cfg, "daily_spark");
    for u in members(state, couple_id).await? {
        earn(
            state,
            couple_id,
            u,
            day,
            "daily_spark",
            &day.to_string(),
            coins,
            xp,
        )
        .await?;
    }
    on_streak_changed(state, couple_id, day).await?;
    evaluate_weekly_house(state, couple_id, day).await?;
    Ok(())
}

/// Streak advanced or repaired: pay any newly crossed milestones.
pub async fn on_streak_changed(state: &AppState, couple_id: Uuid, day: NaiveDate) -> ApiResult<()> {
    let count: i32 = sqlx::query_scalar("SELECT streak_count FROM couples WHERE id = $1")
        .bind(couple_id)
        .fetch_one(&state.pool)
        .await?;
    let cfg = load_config(state).await?;
    let coins = earn_of(&cfg, "streak_milestone");
    let xp = xp_of(&cfg, "streak_milestone");
    let users = members(state, couple_id).await?;
    for milestone in &cfg.milestones {
        if count >= *milestone {
            for u in &users {
                earn(
                    state,
                    couple_id,
                    *u,
                    day,
                    "streak_milestone",
                    &format!("m{milestone}"),
                    coins,
                    xp,
                )
                .await?;
            }
        }
    }
    Ok(())
}

pub async fn on_note(
    state: &AppState,
    couple_id: Uuid,
    user_id: Uuid,
    note_id: Uuid,
    day: NaiveDate,
) -> ApiResult<()> {
    let cfg = load_config(state).await?;
    earn(
        state,
        couple_id,
        user_id,
        day,
        "note",
        &note_id.to_string(),
        earn_of(&cfg, "note"),
        xp_of(&cfg, "note"),
    )
    .await?;
    evaluate_weekly_house(state, couple_id, day).await?;
    Ok(())
}

pub async fn on_drawing(
    state: &AppState,
    couple_id: Uuid,
    user_id: Uuid,
    drawing_id: Uuid,
    day: NaiveDate,
) -> ApiResult<()> {
    let cfg = load_config(state).await?;
    earn(
        state,
        couple_id,
        user_id,
        day,
        "drawing",
        &drawing_id.to_string(),
        earn_of(&cfg, "drawing"),
        xp_of(&cfg, "drawing"),
    )
    .await?;
    evaluate_weekly_house(state, couple_id, day).await?;
    Ok(())
}

pub async fn on_memory(
    state: &AppState,
    couple_id: Uuid,
    user_id: Uuid,
    memory_id: Uuid,
    day: NaiveDate,
) -> ApiResult<()> {
    let cfg = load_config(state).await?;
    earn(
        state,
        couple_id,
        user_id,
        day,
        "memory",
        &memory_id.to_string(),
        earn_of(&cfg, "memory"),
        xp_of(&cfg, "memory"),
    )
    .await?;
    evaluate_weekly_house(state, couple_id, day).await?;
    Ok(())
}

/// A plan moved to done: pay the shared plan reward once per plan and check
/// promise redemption (only the recipient completes the promise) and the
/// weekly goal.
pub async fn on_plan_done(
    state: &AppState,
    couple_id: Uuid,
    plan_id: Uuid,
    by_user: Uuid,
    day: NaiveDate,
) -> ApiResult<()> {
    let cfg = load_config(state).await?;
    let coins = earn_of(&cfg, "plan_done");
    let xp = xp_of(&cfg, "plan_done");
    for u in members(state, couple_id).await? {
        earn(
            state,
            couple_id,
            u,
            day,
            "plan_done",
            &plan_id.to_string(),
            coins,
            xp,
        )
        .await?;
    }
    // A promise linked to this plan completes only when the recipient
    // redeems it by marking the plan done.
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, couple_id).await?;
    let row: Option<(Uuid, Uuid, String)> = sqlx::query_as(
        "SELECT id, recipient_id, state FROM promises
         WHERE plan_id = $1 AND couple_id = $2 FOR UPDATE",
    )
    .bind(plan_id)
    .bind(couple_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((pid, recipient, pstate)) = row {
        if pstate == "scheduled" && recipient == by_user {
            sqlx::query(
                "UPDATE promises SET state = 'completed', completed_at = now()
                 WHERE id = $1",
            )
            .bind(pid)
            .execute(&mut *tx)
            .await?;
        }
    }
    tx.commit().await?;
    evaluate_weekly_house(state, couple_id, day).await?;
    Ok(())
}

/// Plan status changed. Cancelling a plan linked to a scheduled promise
/// returns the promise to accepted (it can be rescheduled, no refund).
pub async fn on_plan_status(
    state: &AppState,
    couple_id: Uuid,
    plan_id: Uuid,
    previous: &str,
    next: &str,
) -> ApiResult<()> {
    if previous == next {
        return Ok(());
    }
    if next == "cancelled" {
        let mut tx = state.pool.begin().await?;
        lock_couple(&mut tx, couple_id).await?;
        sqlx::query(
            "UPDATE promises SET state = 'accepted', plan_id = NULL, scheduled_at = NULL
             WHERE plan_id = $1 AND couple_id = $2 AND state = 'scheduled'",
        )
        .bind(plan_id)
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
    }
    Ok(())
}

/// Plan deleted: the linked promise goes back to accepted, never silently
/// lost and never refunded (the promise is still owed).
pub async fn on_plan_deleted(state: &AppState, couple_id: Uuid, plan_id: Uuid) -> ApiResult<()> {
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, couple_id).await?;
    sqlx::query(
        "UPDATE promises SET state = 'accepted', plan_id = NULL, scheduled_at = NULL
         WHERE plan_id = $1 AND couple_id = $2 AND state = 'scheduled'",
    )
    .bind(plan_id)
    .bind(couple_id)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(())
}

/// Participation reward for an arcade session. Abandoned games earn
/// nothing; eligible games pay both partners for playing and, on a natural
/// finish, the winner gets the small bonus. Never paid for a resignation.
#[allow(clippy::too_many_arguments)]
pub async fn award_game(
    state: &AppState,
    couple_id: Uuid,
    game_id: Uuid,
    kind: &str,
    winner: Option<Uuid>,
    natural_finish: bool,
    turns: i64,
    duration_secs: i64,
    users: &[Uuid],
    day: NaiveDate,
) -> ApiResult<()> {
    let cfg = load_config(state).await?;
    let live = cfg.live_game_kinds.iter().any(|k| k == kind);
    if duration_secs < cfg.game_min_seconds {
        return Ok(());
    }
    if turns < cfg.game_min_turns && !live {
        return Ok(());
    }
    let play_coins = earn_of(&cfg, "arcade_play");
    let play_xp = xp_of(&cfg, "arcade_play");
    for u in users {
        earn(
            state,
            couple_id,
            *u,
            day,
            "arcade_play",
            &format!("{game_id}:play"),
            play_coins,
            play_xp,
        )
        .await?;
    }
    if natural_finish {
        if let Some(w) = winner {
            earn(
                state,
                couple_id,
                w,
                day,
                "arcade_win",
                &format!("{game_id}:win"),
                earn_of(&cfg, "arcade_win"),
                xp_of(&cfg, "arcade_win"),
            )
            .await?;
        }
    }
    Ok(())
}

// ---------- purchase core ----------

#[derive(Clone, Copy, Debug)]
pub struct Ctx {
    pub couple_id: Uuid,
    pub user_id: Uuid,
    pub day: NaiveDate,
}

async fn cached_request(
    tx: &mut Transaction<'_, Postgres>,
    ctx: &Ctx,
    idem: &str,
) -> ApiResult<Option<Value>> {
    let cached: Option<Value> = sqlx::query_scalar(
        "SELECT response FROM economy_requests
         WHERE couple_id = $1 AND user_id = $2 AND idem_key = $3",
    )
    .bind(ctx.couple_id)
    .bind(ctx.user_id)
    .bind(idem)
    .fetch_optional(&mut **tx)
    .await?;
    Ok(cached)
}

async fn store_request(
    tx: &mut Transaction<'_, Postgres>,
    ctx: &Ctx,
    idem: &str,
    kind: &str,
    response: &Value,
) -> ApiResult<()> {
    sqlx::query(
        "INSERT INTO economy_requests (couple_id, user_id, idem_key, kind, response)
         VALUES ($1,$2,$3,$4,$5)",
    )
    .bind(ctx.couple_id)
    .bind(ctx.user_id)
    .bind(idem)
    .bind(kind)
    .bind(response)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

/// Atomically buy a shop item. `target` is me/partner/house depending on
/// the category; `pay_from` is personal or house (house only for pip items).
pub async fn buy_item(
    state: &AppState,
    ctx: &Ctx,
    item_key: &str,
    target: &str,
    pay_from: &str,
    idem: &str,
) -> ApiResult<Value> {
    if !valid_idem(idem) {
        return Err(ApiError::bad_request("invalid_idem"));
    }
    let cfg = load_config(state).await?;
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, ctx.couple_id).await?;
    if let Some(resp) = cached_request(&mut tx, ctx, idem).await? {
        tx.commit().await?;
        return Ok(resp);
    }
    let item: Option<(String, String, String, i32, String)> = sqlx::query_as(
        "SELECT category, title, description, price, grant_key FROM shop_items
         WHERE key = $1 AND active",
    )
    .bind(item_key)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((category, title, description, price, grant)) = item else {
        return Err(ApiError::bad_request("invalid_item"));
    };
    let price = price as i64;
    let partner = partner_user(state, ctx.couple_id, ctx.user_id).await?;

    let mut owner: Option<Uuid> = None; // Some = personal ownership target
    let mut wallet_house = false;
    let mut promise_id: Option<Uuid> = None;
    let mut gift = false;
    match category.as_str() {
        "pip" => {
            if target != "house" && !target.is_empty() {
                return Err(ApiError::bad_request("invalid_target"));
            }
            wallet_house = pay_from == "house";
            if pay_from != "personal" && pay_from != "house" {
                return Err(ApiError::bad_request("invalid_wallet"));
            }
            let owned: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM house_items WHERE couple_id = $1 AND item_key = $2)",
            )
            .bind(ctx.couple_id)
            .bind(&grant)
            .fetch_one(&mut *tx)
            .await?;
            if owned {
                return Err(ApiError::conflict("already_owned"));
            }
        }
        "look" => {
            if pay_from == "house" {
                return Err(ApiError::bad_request("invalid_wallet"));
            }
            match target {
                "me" | "" => owner = Some(ctx.user_id),
                "partner" => {
                    let p = partner.ok_or_else(|| ApiError::bad_request("no_partner"))?;
                    owner = Some(p);
                    gift = true;
                }
                _ => return Err(ApiError::bad_request("invalid_target")),
            }
            let who = owner.ok_or_else(ApiError::internal)?;
            let owned: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM user_items
                 WHERE couple_id = $1 AND user_id = $2 AND item_key = $3)",
            )
            .bind(ctx.couple_id)
            .bind(who)
            .bind(&grant)
            .fetch_one(&mut *tx)
            .await?;
            if owned {
                return Err(ApiError::conflict("already_owned"));
            }
        }
        "promise" => {
            if target != "partner" {
                return Err(ApiError::bad_request("invalid_target"));
            }
            if pay_from == "house" {
                return Err(ApiError::bad_request("invalid_wallet"));
            }
            let p = partner.ok_or_else(|| ApiError::bad_request("no_partner"))?;
            gift = true;
            let pid = Uuid::new_v4();
            sqlx::query(
                "INSERT INTO promises
                    (id, couple_id, buyer_id, recipient_id, source_item, title,
                     description, price_paid, state)
                 VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'purchased')",
            )
            .bind(pid)
            .bind(ctx.couple_id)
            .bind(ctx.user_id)
            .bind(p)
            .bind(item_key)
            .bind(&title)
            .bind(&description)
            .bind(price as i32)
            .execute(&mut *tx)
            .await?;
            promise_id = Some(pid);
        }
        _ => return Err(ApiError::bad_request("invalid_item")),
    }

    let (wallet, owner_id) = if wallet_house {
        ("house", None)
    } else {
        ("personal", Some(ctx.user_id))
    };
    let have = wallet_balance_tx(&mut tx, ctx.couple_id, wallet, owner_id).await?;
    if have < price {
        return Err(ApiError::bad_request("insufficient_funds"));
    }
    insert_ledger(
        &mut tx,
        ctx.couple_id,
        wallet,
        owner_id,
        -price,
        "spend",
        "shop",
        &format!("buy:{idem}"),
        promise_id,
        ctx.day,
    )
    .await?;

    match category.as_str() {
        "pip" => {
            sqlx::query(
                "INSERT INTO house_items (couple_id, item_key, acquired_by, source)
                 VALUES ($1,$2,$3,$4)
                 ON CONFLICT (couple_id, item_key) DO NOTHING",
            )
            .bind(ctx.couple_id)
            .bind(&grant)
            .bind(ctx.user_id)
            .bind(if gift { "gift" } else { "buy" })
            .execute(&mut *tx)
            .await?;
        }
        "look" => {
            sqlx::query(
                "INSERT INTO user_items (couple_id, user_id, item_key, acquired_by, source)
                 VALUES ($1,$2,$3,$4,$5)
                 ON CONFLICT (couple_id, user_id, item_key) DO NOTHING",
            )
            .bind(ctx.couple_id)
            .bind(owner.ok_or_else(ApiError::internal)?)
            .bind(&grant)
            .bind(ctx.user_id)
            .bind(if gift { "gift" } else { "buy" })
            .execute(&mut *tx)
            .await?;
        }
        _ => {}
    }

    if gift {
        insert_capped_xp(
            &mut tx,
            &cfg,
            ctx.couple_id,
            ctx.user_id,
            xp_of(&cfg, "gift_sent"),
            "gift_sent",
            &format!("gift:{idem}"),
            ctx.day,
        )
        .await?;
    }

    let response = json!({
        "ok": true,
        "item_key": item_key,
        "grant": grant,
        "category": category,
        "price": price,
        "wallet": wallet,
        "gift": gift,
        "promise_id": promise_id,
    });
    store_request(&mut tx, ctx, idem, "buy", &response).await?;
    tx.commit().await?;
    if gift {
        let id = promise_id
            .map(|p| p.to_string())
            .unwrap_or_else(|| item_key.to_string());
        state.notify_partner(ctx.couple_id, ctx.user_id, "gift", id);
    }
    Ok(response)
}

// ---------- custom rewards ----------

pub async fn create_custom(
    state: &AppState,
    ctx: &Ctx,
    title: &str,
    description: Option<&str>,
    price: i64,
    idem: &str,
) -> ApiResult<Value> {
    if !valid_idem(idem) {
        return Err(ApiError::bad_request("invalid_idem"));
    }
    let cfg = load_config(state).await?;
    let title = title.trim();
    if title.is_empty() || title.chars().count() > 200 {
        return Err(ApiError::bad_request("invalid_title"));
    }
    if price < 10 || price > cfg.custom_reward_max {
        return Err(ApiError::bad_request("invalid_price"));
    }
    let description = description
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    if description
        .as_ref()
        .is_some_and(|d| d.chars().count() > 1000)
    {
        return Err(ApiError::bad_request("invalid_description"));
    }
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, ctx.couple_id).await?;
    if let Some(resp) = cached_request(&mut tx, ctx, idem).await? {
        tx.commit().await?;
        return Ok(resp);
    }
    let id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO custom_rewards (id, couple_id, created_by, title, description, price)
         VALUES ($1,$2,$3,$4,$5,$6)",
    )
    .bind(id)
    .bind(ctx.couple_id)
    .bind(ctx.user_id)
    .bind(title)
    .bind(&description)
    .bind(price as i32)
    .execute(&mut *tx)
    .await?;
    let response = json!({
        "ok": true,
        "id": id,
        "title": title,
        "description": description,
        "price": price,
    });
    store_request(&mut tx, ctx, idem, "custom_create", &response).await?;
    tx.commit().await?;
    Ok(response)
}

pub async fn deactivate_custom(state: &AppState, ctx: &Ctx, id: Uuid) -> ApiResult<Value> {
    let res = sqlx::query(
        "UPDATE custom_rewards SET active = false
         WHERE id = $1 AND couple_id = $2 AND created_by = $3",
    )
    .bind(id)
    .bind(ctx.couple_id)
    .bind(ctx.user_id)
    .execute(&state.pool)
    .await?;
    if res.rows_affected() == 0 {
        return Err(ApiError::not_found());
    }
    Ok(json!({ "ok": true }))
}

pub async fn buy_custom(
    state: &AppState,
    ctx: &Ctx,
    reward_id: Uuid,
    idem: &str,
) -> ApiResult<Value> {
    if !valid_idem(idem) {
        return Err(ApiError::bad_request("invalid_idem"));
    }
    let cfg = load_config(state).await?;
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, ctx.couple_id).await?;
    if let Some(resp) = cached_request(&mut tx, ctx, idem).await? {
        tx.commit().await?;
        return Ok(resp);
    }
    let reward: Option<(Uuid, String, Option<String>, i32)> = sqlx::query_as(
        "SELECT created_by, title, description, price FROM custom_rewards
         WHERE id = $1 AND couple_id = $2 AND active",
    )
    .bind(reward_id)
    .bind(ctx.couple_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((created_by, title, description, price)) = reward else {
        return Err(ApiError::bad_request("invalid_item"));
    };
    if created_by == ctx.user_id {
        return Err(ApiError::bad_request("own_reward"));
    }
    let partner = partner_user(state, ctx.couple_id, ctx.user_id).await?;
    let recipient = partner.ok_or_else(|| ApiError::bad_request("no_partner"))?;
    let price = price as i64;
    let have = wallet_balance_tx(&mut tx, ctx.couple_id, "personal", Some(ctx.user_id)).await?;
    if have < price {
        return Err(ApiError::bad_request("insufficient_funds"));
    }
    let promise_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO promises
            (id, couple_id, buyer_id, recipient_id, custom_reward_id, title,
             description, price_paid, state)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'purchased')",
    )
    .bind(promise_id)
    .bind(ctx.couple_id)
    .bind(ctx.user_id)
    .bind(recipient)
    .bind(reward_id)
    .bind(&title)
    .bind(&description)
    .bind(price as i32)
    .execute(&mut *tx)
    .await?;
    insert_ledger(
        &mut tx,
        ctx.couple_id,
        "personal",
        Some(ctx.user_id),
        -price,
        "spend",
        "shop",
        &format!("buy:{idem}"),
        Some(promise_id),
        ctx.day,
    )
    .await?;
    insert_capped_xp(
        &mut tx,
        &cfg,
        ctx.couple_id,
        ctx.user_id,
        xp_of(&cfg, "gift_sent"),
        "gift_sent",
        &format!("gift:{idem}"),
        ctx.day,
    )
    .await?;
    let response = json!({
        "ok": true,
        "custom_reward_id": reward_id,
        "price": price,
        "promise_id": promise_id,
        "gift": true,
    });
    store_request(&mut tx, ctx, idem, "custom_buy", &response).await?;
    tx.commit().await?;
    state.notify_partner(ctx.couple_id, ctx.user_id, "gift", promise_id.to_string());
    Ok(response)
}

// ---------- jar and Pip ----------

pub async fn jar_deposit(state: &AppState, ctx: &Ctx, amount: i64, idem: &str) -> ApiResult<Value> {
    if !valid_idem(idem) {
        return Err(ApiError::bad_request("invalid_idem"));
    }
    if !(1..=1_000_000).contains(&amount) {
        return Err(ApiError::bad_request("invalid_amount"));
    }
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, ctx.couple_id).await?;
    if let Some(resp) = cached_request(&mut tx, ctx, idem).await? {
        tx.commit().await?;
        return Ok(resp);
    }
    let have = wallet_balance_tx(&mut tx, ctx.couple_id, "personal", Some(ctx.user_id)).await?;
    if have < amount {
        return Err(ApiError::bad_request("insufficient_funds"));
    }
    insert_ledger(
        &mut tx,
        ctx.couple_id,
        "personal",
        Some(ctx.user_id),
        -amount,
        "jar_deposit",
        "jar",
        &format!("jar:{idem}:out"),
        None,
        ctx.day,
    )
    .await?;
    insert_ledger(
        &mut tx,
        ctx.couple_id,
        "house",
        None,
        amount,
        "jar_credit",
        "jar",
        &format!("jar:{idem}:in"),
        None,
        ctx.day,
    )
    .await?;
    let response = json!({ "ok": true, "amount": amount });
    store_request(&mut tx, ctx, idem, "jar", &response).await?;
    tx.commit().await?;
    Ok(response)
}

pub async fn set_pip(
    state: &AppState,
    ctx: &Ctx,
    accessory: Option<String>,
    habitat: Option<String>,
) -> ApiResult<Value> {
    for key in [accessory.as_deref(), habitat.as_deref()]
        .into_iter()
        .flatten()
    {
        let owned: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM house_items WHERE couple_id = $1 AND item_key = $2)",
        )
        .bind(ctx.couple_id)
        .bind(key)
        .fetch_one(&state.pool)
        .await?;
        if !owned {
            return Err(ApiError::forbidden("not_owned"));
        }
    }
    sqlx::query("UPDATE couples SET pip_accessory = $2, pip_habitat = $3 WHERE id = $1")
        .bind(ctx.couple_id)
        .bind(&accessory)
        .bind(&habitat)
        .execute(&state.pool)
        .await?;
    Ok(json!({ "ok": true, "accessory": accessory, "habitat": habitat }))
}

// ---------- promises ----------

type PromiseRow = (
    Uuid,
    Uuid,
    Uuid,
    String,
    Option<String>,
    i32,
    String,
    Option<Uuid>,
    Option<DateTime<Utc>>,
    DateTime<Utc>,
    Option<DateTime<Utc>>,
    Option<DateTime<Utc>>,
);

fn promise_json(user: Uuid, r: &PromiseRow) -> Value {
    json!({
        "id": r.0,
        "buyer_id": r.1,
        "recipient_id": r.2,
        "role": if r.1 == user { "buyer" } else { "recipient" },
        "title": r.3,
        "description": r.4,
        "price_paid": r.5,
        "state": r.6,
        "plan_id": r.7,
        "plan_starts_at": r.8,
        "created_at": r.9,
        "scheduled_at": r.10,
        "completed_at": r.11,
    })
}

pub async fn list_promises(state: &AppState, ctx: &Ctx) -> ApiResult<Value> {
    let rows: Vec<PromiseRow> = sqlx::query_as(
        "SELECT p.id, p.buyer_id, p.recipient_id, p.title, p.description,
                p.price_paid, p.state, p.plan_id, pl.starts_at, p.created_at,
                p.scheduled_at, p.completed_at
         FROM promises p LEFT JOIN plans pl ON pl.id = p.plan_id
         WHERE p.couple_id = $1
         ORDER BY p.created_at DESC LIMIT 100",
    )
    .bind(ctx.couple_id)
    .fetch_all(&state.pool)
    .await?;
    let list: Vec<Value> = rows.iter().map(|r| promise_json(ctx.user_id, r)).collect();
    Ok(json!({ "promises": list }))
}

async fn refund_promise(
    tx: &mut Transaction<'_, Postgres>,
    ctx: &Ctx,
    promise_id: Uuid,
    buyer_id: Uuid,
    price: i64,
) -> ApiResult<()> {
    insert_ledger(
        tx,
        ctx.couple_id,
        "personal",
        Some(buyer_id),
        price,
        "refund",
        "promise_refund",
        &format!("refund:promise:{promise_id}"),
        Some(promise_id),
        ctx.day,
    )
    .await?;
    Ok(())
}

pub async fn promise_action(
    state: &AppState,
    ctx: &Ctx,
    id: Uuid,
    action: &str,
    starts_at: Option<DateTime<Utc>>,
) -> ApiResult<Value> {
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, ctx.couple_id).await?;
    let row: Option<(
        Uuid,
        Uuid,
        String,
        String,
        Option<String>,
        i32,
        Option<Uuid>,
    )> = sqlx::query_as(
        "SELECT buyer_id, recipient_id, state, title, description, price_paid, plan_id
             FROM promises WHERE id = $1 AND couple_id = $2 FOR UPDATE",
    )
    .bind(id)
    .bind(ctx.couple_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((buyer, recipient, pstate, title, description, price, plan_id)) = row else {
        return Err(ApiError::not_found());
    };
    let is_buyer = ctx.user_id == buyer;
    let is_recipient = ctx.user_id == recipient;
    let notify_kind = "promise";
    match action {
        "accept" => {
            if pstate != "purchased" {
                return Err(ApiError::conflict("invalid_state"));
            }
            if !is_recipient {
                return Err(ApiError::forbidden("not_allowed"));
            }
            sqlx::query(
                "UPDATE promises SET state = 'accepted', accepted_at = now() WHERE id = $1",
            )
            .bind(id)
            .execute(&mut *tx)
            .await?;
        }
        "decline" => {
            if pstate != "purchased" {
                return Err(ApiError::conflict("invalid_state"));
            }
            if !is_recipient {
                return Err(ApiError::forbidden("not_allowed"));
            }
            sqlx::query("UPDATE promises SET state = 'declined', closed_at = now() WHERE id = $1")
                .bind(id)
                .execute(&mut *tx)
                .await?;
            refund_promise(&mut tx, ctx, id, buyer, price as i64).await?;
        }
        "cancel" => {
            if pstate != "purchased" {
                return Err(ApiError::conflict("invalid_state"));
            }
            if !is_buyer {
                return Err(ApiError::forbidden("not_allowed"));
            }
            sqlx::query("UPDATE promises SET state = 'cancelled', closed_at = now() WHERE id = $1")
                .bind(id)
                .execute(&mut *tx)
                .await?;
            refund_promise(&mut tx, ctx, id, buyer, price as i64).await?;
        }
        "schedule" => {
            if pstate != "accepted" {
                return Err(ApiError::conflict("invalid_state"));
            }
            let Some(when) = starts_at else {
                return Err(ApiError::bad_request("missing_date"));
            };
            let plan = Uuid::new_v4();
            sqlx::query(
                "INSERT INTO plans
                    (id, couple_id, author_id, title, notes, starts_at, status)
                 VALUES ($1,$2,$3,$4,$5,$6,'planned')",
            )
            .bind(plan)
            .bind(ctx.couple_id)
            .bind(ctx.user_id)
            .bind(&title)
            .bind(&description)
            .bind(when)
            .execute(&mut *tx)
            .await?;
            sqlx::query(
                "UPDATE promises
                 SET state = 'scheduled', plan_id = $2, scheduled_at = now()
                 WHERE id = $1",
            )
            .bind(id)
            .bind(plan)
            .execute(&mut *tx)
            .await?;
        }
        "redeem" => {
            if pstate != "scheduled" {
                return Err(ApiError::conflict("invalid_state"));
            }
            if !is_recipient {
                return Err(ApiError::forbidden("not_allowed"));
            }
            if let Some(plan) = plan_id {
                sqlx::query(
                    "UPDATE plans SET status = 'done', updated_at = now()
                     WHERE id = $1 AND couple_id = $2",
                )
                .bind(plan)
                .bind(ctx.couple_id)
                .execute(&mut *tx)
                .await?;
            }
            sqlx::query(
                "UPDATE promises SET state = 'completed', completed_at = now() WHERE id = $1",
            )
            .bind(id)
            .execute(&mut *tx)
            .await?;
        }
        _ => return Err(ApiError::bad_request("invalid_action")),
    }
    tx.commit().await?;

    // Plan-side effects of redeem (plan marked done) are applied in the
    // same transaction above; plan reward for a redeemed plan is paid here.
    if action == "redeem" {
        if let Some(plan) = plan_id {
            on_plan_done(state, ctx.couple_id, plan, ctx.user_id, ctx.day).await?;
        }
    }
    if action != "schedule" || ctx.user_id != buyer {
        state.notify_partner(ctx.couple_id, ctx.user_id, notify_kind, id.to_string());
    }
    let rows: Vec<PromiseRow> = sqlx::query_as(
        "SELECT p.id, p.buyer_id, p.recipient_id, p.title, p.description,
                p.price_paid, p.state, p.plan_id, pl.starts_at, p.created_at,
                p.scheduled_at, p.completed_at
         FROM promises p LEFT JOIN plans pl ON pl.id = p.plan_id
         WHERE p.id = $1",
    )
    .bind(id)
    .fetch_all(&state.pool)
    .await?;
    rows.first()
        .map(|r| promise_json(ctx.user_id, r))
        .ok_or_else(ApiError::not_found)
}

// ---------- reconciliation (hourly; GET handlers stay pure) ----------

async fn expire_promise(state: &AppState, id: Uuid) -> ApiResult<()> {
    let row: Option<(Uuid, Uuid, String, i32)> =
        sqlx::query_as("SELECT couple_id, buyer_id, state, price_paid FROM promises WHERE id = $1")
            .bind(id)
            .fetch_optional(&state.pool)
            .await?;
    let Some((couple_id, buyer, pstate, price)) = row else {
        return Ok(());
    };
    if pstate != "purchased" {
        return Ok(());
    }
    let day: NaiveDate = sqlx::query_scalar("SELECT CURRENT_DATE")
        .fetch_one(&state.pool)
        .await?;
    let ctx = Ctx {
        couple_id,
        user_id: buyer,
        day,
    };
    let mut tx = state.pool.begin().await?;
    lock_couple(&mut tx, couple_id).await?;
    let still: Option<(String,)> = sqlx::query_as(
        "SELECT state FROM promises WHERE id = $1 AND state = 'purchased' FOR UPDATE",
    )
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?;
    if still.is_none() {
        tx.commit().await?;
        return Ok(());
    }
    sqlx::query("UPDATE promises SET state = 'expired', closed_at = now() WHERE id = $1")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    refund_promise(&mut tx, &ctx, id, buyer, price as i64).await?;
    tx.commit().await?;
    Ok(())
}

pub async fn reconcile_once(state: &AppState) -> ApiResult<()> {
    let cfg = load_config(state).await?;

    // Expire stale purchases and refund them.
    let stale: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM promises
         WHERE state = 'purchased'
           AND created_at < now() - make_interval(days => $1)",
    )
    .bind(cfg.promise_expiry_days as i32)
    .fetch_all(&state.pool)
    .await?;
    for id in stale {
        if let Err(e) = expire_promise(state, id).await {
            eprintln!("promise expiry failed: {e:?}");
        }
    }

    // Abandoned games: idle active sessions are cancelled and earn nothing.
    let _ = sqlx::query(
        "WITH expired AS (
             UPDATE games SET status = 'cancelled', current_turn = NULL,
                 finished_at = now(), version = version + 1, updated_at = now()
             WHERE status = 'active'
               AND updated_at < now() - make_interval(days => $1)
             RETURNING id
         )
         DELETE FROM game_secrets WHERE game_id IN (SELECT id FROM expired)",
    )
    .bind(cfg.game_idle_days as i32)
    .execute(&state.pool)
    .await?;

    // Weekly goal catch-up for houses whose target is already met.
    let couples: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM couples")
        .fetch_all(&state.pool)
        .await?;
    for couple_id in couples {
        let (tz_a, tz_b) = couple_timezones(state, couple_id).await?;
        let day = streak::couple_day(
            tz_a.as_deref(),
            tz_b.as_deref(),
            state.config.streak_utc_offset_minutes,
            Utc::now(),
        );
        if let Err(e) = evaluate_weekly_house(state, couple_id, day).await {
            eprintln!("weekly reconcile failed: {e:?}");
        }
    }
    Ok(())
}

pub async fn reconcile_loop(state: AppState) {
    loop {
        tokio::time::sleep(std::time::Duration::from_secs(3600)).await;
        if let Err(e) = reconcile_once(&state).await {
            eprintln!("economy reconcile failed: {e:?}");
        }
    }
}

// ---------- handlers ----------

fn ctx_of(auth: &AuthUser, state: &AppState, couple_id: Uuid) -> Ctx {
    Ctx {
        couple_id,
        user_id: auth.user_id,
        day: auth.today(&state.config),
    }
}

pub async fn economy_summary(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let cfg = load_config(&state).await?;
    let partner = partner_user(&state, couple_id, auth.user_id).await?;

    let you_coins = balance(&state, couple_id, "personal", Some(auth.user_id)).await?;
    let partner_coins = match partner {
        Some(p) => balance(&state, couple_id, "personal", Some(p)).await?,
        None => 0,
    };
    let house_coins = balance(&state, couple_id, "house", None).await?;

    let you_xp = xp_total(&state, couple_id, auth.user_id).await?;
    let partner_xp = match partner {
        Some(p) => xp_total(&state, couple_id, p).await?,
        None => 0,
    };
    let pip_xp = house_xp_total(&state, couple_id).await?;

    let pip: Option<(
        Option<String>,
        Option<String>,
        Option<String>,
        Option<String>,
        Option<Uuid>,
    )> = sqlx::query_as(
        "SELECT pip_accessory, pip_habitat, pet_name, pet_name_proposal, pet_name_proposed_by
             FROM couples WHERE id = $1",
    )
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    let (pip_accessory, pip_habitat, pet_name, pet_proposal, pet_proposed_by) =
        pip.unwrap_or((None, None, None, None, None));

    let day = auth.today(&state.config);
    let week_start = monday_of(day);
    let progress = weekly_progress(
        &state,
        couple_id,
        week_start,
        day,
        auth.timezone.as_deref(),
        auth.partner_timezone.as_deref(),
    )
    .await?;

    let pending: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM promises
         WHERE couple_id = $1 AND recipient_id = $2 AND state = 'purchased'",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .fetch_one(&state.pool)
    .await?;

    Ok(Json(json!({
        "coins": { "you": you_coins, "partner": partner_coins, "house": house_coins },
        "levels": {
            "you": level_for(you_xp),
            "partner": level_for(partner_xp),
            "pip": level_for(pip_xp),
        },
        "pip": { "accessory": pip_accessory, "habitat": pip_habitat },
        "pet": {
            "name": pet_name,
            "proposal": pet_proposal,
            "proposal_mine": pet_proposed_by == Some(auth.user_id),
        },
        "weekly": {
            "progress": progress,
            "target": cfg.weekly_target,
            "week_start": week_start,
        },
        "earn": cfg.earn,
        "xp": cfg.xp,
        "caps": cfg.caps,
        "promises_pending": pending,
        "has_partner": partner.is_some(),
    })))
}

pub async fn economy_ledger(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let partner = partner_user(&state, couple_id, auth.user_id).await?;
    let rows: Vec<(
        Uuid,
        String,
        Option<Uuid>,
        i64,
        String,
        String,
        NaiveDate,
        DateTime<Utc>,
        Option<Uuid>,
    )> = sqlx::query_as(
        "SELECT id, wallet, user_id, delta::bigint, kind, reason, day, created_at, ref_id
         FROM coin_ledger
         WHERE couple_id = $1
           AND (wallet = 'house' OR user_id = $2 OR ($3::uuid IS NOT NULL AND user_id = $3))
         ORDER BY created_at DESC
         LIMIT 100",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(partner)
    .fetch_all(&state.pool)
    .await?;
    let entries: Vec<Value> = rows
        .iter()
        .map(|r| {
            json!({
                "id": r.0,
                "wallet": r.1,
                "mine": r.2 == Some(auth.user_id),
                "house": r.1 == "house",
                "delta": r.3,
                "kind": r.4,
                "reason": r.5,
                "day": r.6,
                "created_at": r.7,
                "ref_id": r.8,
            })
        })
        .collect();
    Ok(Json(json!({ "entries": entries })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct JarBody {
    pub amount: i64,
    pub idem: String,
}

pub async fn economy_jar(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<JarBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    Ok(Json(
        jar_deposit(&state, &ctx, body.amount, &body.idem).await?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PipBody {
    pub accessory: Option<String>,
    pub habitat: Option<String>,
}

pub async fn pip_equip(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<PipBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    Ok(Json(
        set_pip(&state, &ctx, body.accessory, body.habitat).await?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PetNameBody {
    pub name: String,
}

/// Propose the bird's name. It only becomes the shared name once the
/// other partner accepts, so one person can never rename unilaterally.
pub async fn pet_propose(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<PetNameBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let name = body.name.trim();
    if name.is_empty() || name.chars().count() > 20 || name.chars().any(char::is_control) {
        return Err(ApiError::bad_request("invalid_name"));
    }
    sqlx::query(
        "UPDATE couples SET pet_name_proposal = $2, pet_name_proposed_by = $3 WHERE id = $1",
    )
    .bind(couple_id)
    .bind(name)
    .bind(auth.user_id)
    .execute(&state.pool)
    .await?;
    Ok(Json(json!({
        "ok": true,
        "pet": { "proposal": name, "proposal_mine": true },
    })))
}

/// Accept your partner's pending proposal. Your own proposal is rejected:
/// agreement takes two.
pub async fn pet_accept(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let row: Option<(Option<String>, Option<Uuid>)> =
        sqlx::query_as("SELECT pet_name_proposal, pet_name_proposed_by FROM couples WHERE id = $1")
            .bind(couple_id)
            .fetch_optional(&state.pool)
            .await?;
    let (proposal, proposed_by) = row.unwrap_or((None, None));
    let Some(proposal) = proposal else {
        return Err(ApiError::bad_request("no_proposal"));
    };
    if proposed_by == Some(auth.user_id) {
        return Err(ApiError::bad_request("own_proposal"));
    }
    sqlx::query(
        "UPDATE couples SET pet_name = $2, pet_name_proposal = NULL, pet_name_proposed_by = NULL
         WHERE id = $1",
    )
    .bind(couple_id)
    .bind(&proposal)
    .execute(&state.pool)
    .await?;
    Ok(Json(json!({
        "ok": true,
        "pet": { "name": proposal, "proposal": null, "proposal_mine": false },
    })))
}

pub async fn shop_list(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let items: Vec<(String, String, String, String, i32, String)> = sqlx::query_as(
        "SELECT key, category, title, description, price, grant_key FROM shop_items
         WHERE active ORDER BY category, sort, key",
    )
    .fetch_all(&state.pool)
    .await?;
    let house: Vec<String> =
        sqlx::query_scalar("SELECT item_key FROM house_items WHERE couple_id = $1")
            .bind(couple_id)
            .fetch_all(&state.pool)
            .await?;
    let mine: Vec<String> =
        sqlx::query_scalar("SELECT item_key FROM user_items WHERE couple_id = $1 AND user_id = $2")
            .bind(couple_id)
            .bind(auth.user_id)
            .fetch_all(&state.pool)
            .await?;
    let pip: Option<(Option<String>, Option<String>)> =
        sqlx::query_as("SELECT pip_accessory, pip_habitat FROM couples WHERE id = $1")
            .bind(couple_id)
            .fetch_optional(&state.pool)
            .await?;
    let (pip_accessory, pip_habitat) = pip.unwrap_or((None, None));

    let out: Vec<Value> = items
        .iter()
        .map(|(key, category, title, description, price, grant)| {
            let owned = match category.as_str() {
                "pip" => house.contains(grant),
                "look" => mine.contains(grant),
                _ => false,
            };
            let equipped = category == "pip"
                && (pip_accessory.as_deref() == Some(grant.as_str())
                    || pip_habitat.as_deref() == Some(grant.as_str()));
            json!({
                "key": key,
                "category": category,
                "title": title,
                "description": description,
                "price": price,
                "grant": grant,
                "owned": owned,
                "equipped": equipped,
            })
        })
        .collect();

    let custom: Vec<(Uuid, Uuid, String, Option<String>, i32, bool)> = sqlx::query_as(
        "SELECT id, created_by, title, description, price, active FROM custom_rewards
         WHERE couple_id = $1 AND active ORDER BY created_at DESC LIMIT 50",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await?;
    let custom_json: Vec<Value> = custom
        .iter()
        .map(|(id, by, title, description, price, active)| {
            json!({
                "id": id,
                "title": title,
                "description": description,
                "price": price,
                "mine": *by == auth.user_id,
                "active": active,
            })
        })
        .collect();

    let cfg = load_config(&state).await?;
    Ok(Json(json!({
        "items": out,
        "custom": custom_json,
        "custom_max": cfg.custom_reward_max,
    })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BuyBody {
    pub item_key: String,
    pub target: Option<String>,
    pub pay_from: Option<String>,
    pub idem: String,
}

pub async fn shop_buy(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<BuyBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    let target = body.target.as_deref().unwrap_or("");
    let pay_from = body.pay_from.as_deref().unwrap_or("personal");
    Ok(Json(
        buy_item(&state, &ctx, &body.item_key, target, pay_from, &body.idem).await?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CustomBody {
    pub title: String,
    pub description: Option<String>,
    pub price: i64,
    pub idem: String,
}

pub async fn shop_custom_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<CustomBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    Ok(Json(
        create_custom(
            &state,
            &ctx,
            &body.title,
            body.description.as_deref(),
            body.price,
            &body.idem,
        )
        .await?,
    ))
}

pub async fn shop_custom_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    let id: Uuid = id.parse().map_err(|_| ApiError::not_found())?;
    Ok(Json(deactivate_custom(&state, &ctx, id).await?))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CustomBuyBody {
    pub idem: String,
}

pub async fn shop_custom_buy(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<CustomBuyBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    let id: Uuid = id.parse().map_err(|_| ApiError::not_found())?;
    Ok(Json(buy_custom(&state, &ctx, id, &body.idem).await?))
}

pub async fn promises_list(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    Ok(Json(list_promises(&state, &ctx).await?))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PromiseActionBody {
    pub action: String,
    pub starts_at: Option<DateTime<Utc>>,
}

pub async fn promises_act(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<PromiseActionBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let ctx = ctx_of(&auth, &state, couple_id);
    let id: Uuid = id.parse().map_err(|_| ApiError::not_found())?;
    Ok(Json(
        promise_action(&state, &ctx, id, &body.action, body.starts_at).await?,
    ))
}
