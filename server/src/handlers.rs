use crate::error::{ApiError, ApiResult};
use crate::security::{self, RefreshDecision};
use crate::streak::Streak;
use crate::{client_ip, issue_session, AppState, AuthUser};
use axum::extract::{ConnectInfo, Path, State};
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use chrono::{DateTime, Datelike, NaiveDate, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use std::net::SocketAddr;
use uuid::Uuid;

// ---------- helpers ----------

fn is_unique_violation(e: &sqlx::Error) -> bool {
    e.as_database_error()
        .and_then(|d| d.code())
        .is_some_and(|c| c == "23505")
}

/// Argon2 is CPU-heavy: keep it off the Tokio worker threads.
async fn hash_secret_async(secret: String) -> ApiResult<String> {
    tokio::task::spawn_blocking(move || security::hash_secret(&secret))
        .await
        .map_err(|_| ApiError::internal())?
        .map_err(|_| ApiError::internal())
}

async fn verify_secret_async(secret: String, phc: String) -> bool {
    tokio::task::spawn_blocking(move || security::verify_secret(&secret, &phc))
        .await
        .unwrap_or(false)
}

async fn partner_of(
    state: &AppState,
    couple_id: Uuid,
    me: Uuid,
) -> ApiResult<Option<(Uuid, String, bool, Option<DateTime<Utc>>, Option<String>)>> {
    let row: Option<(Uuid, String, bool, Option<DateTime<Utc>>, Option<String>)> = sqlx::query_as(
        "SELECT u.id, u.username, m.active, m.last_seen_at, u.character FROM couple_members m
         JOIN users u ON u.id = m.user_id
         WHERE m.couple_id = $1 AND m.user_id <> $2",
    )
    .bind(couple_id)
    .bind(me)
    .fetch_optional(&state.pool)
    .await?;
    Ok(row)
}

async fn load_streak(state: &AppState, couple_id: Uuid) -> ApiResult<Streak> {
    let row: (i32, i32, Option<NaiveDate>, Option<NaiveDate>) = sqlx::query_as(
        "SELECT streak_count, freezes, streak_last_day, repair_deadline FROM couples WHERE id = $1",
    )
    .bind(couple_id)
    .fetch_one(&state.pool)
    .await?;
    Ok(Streak {
        count: row.0,
        freezes: row.1,
        last_day: row.2,
        repair_deadline: row.3,
    })
}

async fn save_streak(state: &AppState, couple_id: Uuid, s: &Streak) -> ApiResult<()> {
    sqlx::query(
        "UPDATE couples SET streak_count=$2, freezes=$3, streak_last_day=$4, repair_deadline=$5
         WHERE id=$1",
    )
    .bind(couple_id)
    .bind(s.count)
    .bind(s.freezes)
    .bind(s.last_day)
    .bind(s.repair_deadline)
    .execute(&state.pool)
    .await?;
    Ok(())
}

fn streak_json(s: &Streak, today: NaiveDate) -> Value {
    json!({
        "day": today,
        "count": s.count,
        "freezes": s.freezes,
        "last_day": s.last_day,
        "repair_available_today": s.repair_deadline == Some(today),
        "repair_deadline": s.repair_deadline,
    })
}

/// Called after a Spark answer lands: if both are in, advance the streak.
async fn maybe_advance_streak(
    state: &AppState,
    couple_id: Uuid,
    today: NaiveDate,
) -> ApiResult<()> {
    let both: i64 =
        sqlx::query_scalar("SELECT count(*) FROM spark_answers WHERE couple_id=$1 AND day=$2")
            .bind(couple_id)
            .bind(today)
            .fetch_one(&state.pool)
            .await?;
    if both >= 2 {
        let s = load_streak(state, couple_id).await?;
        save_streak(state, couple_id, &s.on_both_active(today)).await?;
    }
    Ok(())
}

// ---------- health ----------

pub async fn health(State(state): State<AppState>) -> (StatusCode, Json<Value>) {
    match sqlx::query_scalar::<_, i32>("SELECT 1")
        .fetch_one(&state.pool)
        .await
    {
        Ok(_) => (StatusCode::OK, Json(json!({ "status": "ok" }))),
        Err(_) => (
            StatusCode::SERVICE_UNAVAILABLE,
            Json(json!({ "status": "degraded" })),
        ),
    }
}

// ---------- auth ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Credentials {
    pub username: String,
    pub password: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RegisterBody {
    pub username: String,
    pub password: String,
    /// Optional IANA timezone, e.g. "Africa/Lagos". Sets the streak day.
    pub timezone: Option<String>,
}

pub async fn register(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Json(body): Json<RegisterBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let ip = client_ip(&state, &headers, addr);
    state.rate_limit(&format!("register:{ip}"), 5, 3600)?;
    if !security::valid_username(&body.username) {
        return Err(ApiError::bad_request("invalid_username"));
    }
    if !security::valid_password(&body.password) {
        return Err(ApiError::bad_request("weak_password"));
    }
    let timezone = match &body.timezone {
        None => None,
        Some(tz) => Some(
            crate::streak::valid_timezone(tz)
                .ok_or_else(|| ApiError::bad_request("invalid_timezone"))?,
        ),
    };
    let recovery = security::new_recovery_code();
    let user_id = Uuid::new_v4();
    let password_hash = hash_secret_async(body.password).await?;
    let recovery_hash = hash_secret_async(security::normalise_code(&recovery)).await?;
    let result = sqlx::query(
        "INSERT INTO users (id, username, username_lower, password_hash, recovery_hash, timezone)
         VALUES ($1,$2,$3,$4,$5,$6)",
    )
    .bind(user_id)
    .bind(&body.username)
    .bind(body.username.to_lowercase())
    .bind(&password_hash)
    .bind(&recovery_hash)
    .bind(&timezone)
    .execute(&state.pool)
    .await;
    if let Err(e) = result {
        if is_unique_violation(&e) {
            return Err(ApiError::conflict("username_taken"));
        }
        return Err(e.into());
    }
    let tokens = issue_session(&state, user_id, None).await?;
    security::audit("register", user_id, "success");
    Ok((
        StatusCode::CREATED,
        Json(json!({
            "user_id": user_id,
            "username": body.username,
            "timezone": timezone,
            "recovery_code": recovery, // shown once; only its hash is stored
            "tokens": tokens,
        })),
    ))
}

pub async fn login(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Json(body): Json<Credentials>,
) -> ApiResult<Json<Value>> {
    let ip = client_ip(&state, &headers, addr);
    let lower = body.username.to_lowercase();
    state.rate_limit(&format!("login:{ip}"), 20, 900)?;
    state.rate_limit(&format!("login:{ip}:{lower}"), 10, 900)?;

    let row: Option<(Uuid, String, i32, Option<DateTime<Utc>>)> = sqlx::query_as(
        "SELECT id, password_hash, failed_logins, locked_until FROM users WHERE username_lower=$1",
    )
    .bind(&lower)
    .fetch_optional(&state.pool)
    .await?;

    let Some((user_id, hash, failures, locked_until)) = row else {
        // Burn the same Argon2 work so timing does not enumerate usernames.
        let _ = verify_secret_async(body.password, security::dummy_hash().to_string()).await;
        return Err(ApiError::unauthorized());
    };
    if locked_until.is_some_and(|t| t > Utc::now()) {
        return Err(ApiError(StatusCode::TOO_MANY_REQUESTS, "account_locked"));
    }
    if !verify_secret_async(body.password, hash).await {
        let failures = failures + 1;
        let lock_mins = security::lockout_minutes(failures);
        sqlx::query(
            "UPDATE users SET failed_logins=$2,
             locked_until = CASE WHEN $3 > 0 THEN now() + make_interval(mins => $3) ELSE locked_until END
             WHERE id=$1",
        )
        .bind(user_id)
        .bind(failures)
        .bind(lock_mins as i32)
        .execute(&state.pool)
        .await?;
        security::audit("login", user_id, "failure");
        return Err(ApiError::unauthorized());
    }
    sqlx::query("UPDATE users SET failed_logins=0, locked_until=NULL WHERE id=$1")
        .bind(user_id)
        .execute(&state.pool)
        .await?;
    // New-device login revokes other sessions (DIRECTION 2026-12-15).
    sqlx::query(
        "UPDATE sessions SET revoked_at=now(), revoked_reason='new_login'
         WHERE user_id=$1 AND revoked_at IS NULL",
    )
    .bind(user_id)
    .execute(&state.pool)
    .await?;
    let tokens = issue_session(&state, user_id, None).await?;
    security::audit("login", user_id, "success");
    Ok(Json(json!({ "user_id": user_id, "tokens": tokens })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RefreshBody {
    pub refresh_token: String,
}

pub async fn refresh(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Json(body): Json<RefreshBody>,
) -> ApiResult<Json<Value>> {
    let ip = client_ip(&state, &headers, addr);
    state.rate_limit(&format!("refresh:{ip}"), 60, 60)?;
    let row: Option<(Uuid, Uuid, Uuid, Option<String>, DateTime<Utc>)> = sqlx::query_as(
        "SELECT id, user_id, family_id, revoked_reason, refresh_expires_at
         FROM sessions WHERE refresh_hash=$1",
    )
    .bind(security::token_hash(&body.refresh_token))
    .fetch_optional(&state.pool)
    .await?;
    let Some((session_id, user_id, family_id, reason, expires)) = row else {
        return Err(ApiError::unauthorized());
    };
    match security::refresh_decision(reason.as_deref(), expires <= Utc::now()) {
        RefreshDecision::ReuseDetected => {
            // A rotated-away token came back: assume theft, kill the family.
            security::audit("refresh", user_id, "reuse_detected_family_revoked");
            sqlx::query(
                "UPDATE sessions SET revoked_at=now(), revoked_reason='reuse'
                 WHERE family_id=$1 AND revoked_at IS NULL",
            )
            .bind(family_id)
            .execute(&state.pool)
            .await?;
            Err(ApiError::unauthorized())
        }
        RefreshDecision::Reject => Err(ApiError::unauthorized()),
        RefreshDecision::Rotate => {
            let updated = sqlx::query(
                "UPDATE sessions SET revoked_at=now(), revoked_reason='rotated'
                 WHERE id=$1 AND revoked_at IS NULL",
            )
            .bind(session_id)
            .execute(&state.pool)
            .await?;
            if updated.rows_affected() == 0 {
                return Err(ApiError::unauthorized()); // lost a concurrent rotation
            }
            let tokens = issue_session(&state, user_id, Some(family_id)).await?;
            Ok(Json(json!({ "tokens": tokens })))
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecoverBody {
    pub username: String,
    pub recovery_code: String,
    pub new_password: String,
}

pub async fn recover(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Json(body): Json<RecoverBody>,
) -> ApiResult<Json<Value>> {
    let ip = client_ip(&state, &headers, addr);
    let lower = body.username.to_lowercase();
    // Per IP+username so one user cannot lock themselves out, and per IP
    // alone so cycling usernames cannot bypass the cap (audit H1 hardening):
    // each attempt still runs a dummy Argon2 verify, so this is a CPU DoS.
    state.rate_limit(&format!("recover:{ip}:{lower}"), 5, 900)?;
    state.rate_limit(&format!("recover:{ip}"), 10, 900)?;
    if !security::valid_password(&body.new_password) {
        return Err(ApiError::bad_request("weak_password"));
    }
    let row: Option<(Uuid, String)> =
        sqlx::query_as("SELECT id, recovery_hash FROM users WHERE username_lower=$1")
            .bind(&lower)
            .fetch_optional(&state.pool)
            .await?;
    let Some((user_id, hash)) = row else {
        let _ = verify_secret_async("x".to_string(), security::dummy_hash().to_string()).await;
        return Err(ApiError::unauthorized());
    };
    if !verify_secret_async(security::normalise_code(&body.recovery_code), hash).await {
        return Err(ApiError::unauthorized());
    }
    // Recovery code is single-use: rotate it and revoke every session.
    let recovery = security::new_recovery_code();
    let password_hash = hash_secret_async(body.new_password).await?;
    let recovery_hash = hash_secret_async(security::normalise_code(&recovery)).await?;
    sqlx::query(
        "UPDATE users SET password_hash=$2, recovery_hash=$3, failed_logins=0, locked_until=NULL
         WHERE id=$1",
    )
    .bind(user_id)
    .bind(&password_hash)
    .bind(&recovery_hash)
    .execute(&state.pool)
    .await?;
    sqlx::query(
        "UPDATE sessions SET revoked_at=now(), revoked_reason='recovery'
         WHERE user_id=$1 AND revoked_at IS NULL",
    )
    .bind(user_id)
    .execute(&state.pool)
    .await?;
    let tokens = issue_session(&state, user_id, None).await?;
    Ok(Json(json!({ "recovery_code": recovery, "tokens": tokens })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PasswordBody {
    pub password: String,
}

pub async fn regenerate_recovery(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<PasswordBody>,
) -> ApiResult<Json<Value>> {
    let hash: String = sqlx::query_scalar("SELECT password_hash FROM users WHERE id=$1")
        .bind(auth.user_id)
        .fetch_one(&state.pool)
        .await?;
    if !verify_secret_async(body.password, hash).await {
        return Err(ApiError::unauthorized());
    }
    let recovery = security::new_recovery_code();
    let recovery_hash = hash_secret_async(security::normalise_code(&recovery)).await?;
    sqlx::query("UPDATE users SET recovery_hash=$2 WHERE id=$1")
        .bind(auth.user_id)
        .bind(&recovery_hash)
        .execute(&state.pool)
        .await?;
    Ok(Json(json!({ "recovery_code": recovery })))
}

pub async fn logout(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    sqlx::query(
        "UPDATE sessions SET revoked_at=now(), revoked_reason='logout'
         WHERE family_id=$1 AND revoked_at IS NULL",
    )
    .bind(auth.family_id)
    .execute(&state.pool)
    .await?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn logout_all(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    sqlx::query(
        "UPDATE sessions SET revoked_at=now(), revoked_reason='logout_all'
         WHERE user_id=$1 AND revoked_at IS NULL",
    )
    .bind(auth.user_id)
    .execute(&state.pool)
    .await?;
    Ok(Json(json!({ "ok": true })))
}

// ---------- me / pairing ----------

pub async fn me(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    // Presence: /v1/me is called on launch, on resume and at sign in, so it
    // doubles as the last-seen stamp. Online = seen within two minutes.
    if let Some(couple_id) = auth.couple_id {
        sqlx::query(
            "UPDATE couple_members SET last_seen_at=now() WHERE couple_id=$1 AND user_id=$2",
        )
        .bind(couple_id)
        .bind(auth.user_id)
        .execute(&state.pool)
        .await?;
    }
    let (character, pending_house): (Option<String>, Option<String>) =
        sqlx::query_as("SELECT character, house_name FROM users WHERE id=$1")
            .bind(auth.user_id)
            .fetch_one(&state.pool)
            .await?;
    let (partner, streak, together_since, anniversary, house_name) = match auth.house_id {
        Some(couple_id) => {
            let p = partner_of(&state, couple_id, auth.user_id).await?;
            let s = load_streak(&state, couple_id).await?;
            // Day one: the settable anniversary, or the day the house was
            // made when none is set. Postgres answers in its own (UTC) date.
            let dates: Option<(NaiveDate, Option<NaiveDate>, Option<String>)> = sqlx::query_as(
                "SELECT coalesce(anniversary, created_at::date), anniversary, house_name
                 FROM couples WHERE id = $1",
            )
            .bind(couple_id)
            .fetch_optional(&state.pool)
            .await?;
            let (since, anniversary, house_name) =
                dates.unwrap_or((Utc::now().date_naive(), None, None));
            let partner = p.map(|(_, name, active, last_seen, character)| {
                let online = last_seen.is_some_and(|t| (Utc::now() - t).num_seconds() <= 120);
                json!({
                    "username": name,
                    "active": active,
                    "last_seen_at": last_seen,
                    "online": online,
                    "character": character,
                })
            });
            (
                partner,
                Some(streak_json(&s, auth.today(&state.config))),
                Some(since),
                anniversary,
                house_name.or(pending_house),
            )
        }
        None => (None, None, None, None, pending_house),
    };
    let today = auth.today(&state.config);
    Ok(Json(json!({
        "user_id": auth.user_id,
        "username": auth.username,
        "paired": auth.couple_id.is_some(),
        "disconnected": auth.house_id.is_some() && auth.couple_id.is_none(),
        "character": character,
        "house_name": house_name,
        "partner": partner,
        "timezone": auth.timezone,
        "partner_timezone": auth.partner_timezone,
        "day": today,
        // Inclusive: day one counts as day 1.
        "together_since": together_since,
        "anniversary": anniversary,
        "days_together": together_since.map(|d| (today - d).num_days().max(0) + 1),
        "streak": streak,
    })))
}

/// Characters a partner can pick in the first-run flow. The ids are stored
/// in users.character and drawn by the app's character catalog.
const CHARACTERS: [&str; 4] = ["robin", "sparrow", "owl", "swan"];

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FirstRunBody {
    pub character: String,
    #[serde(default)]
    pub house_name: Option<String>,
    #[serde(default)]
    pub surprise: Option<String>,
}

/// Guided first-run setup: pick a character, name the house and leave one
/// surprise. The surprise is held on the account and sent as a love note
/// when the two accounts pair (see pairing_join).
pub async fn first_run(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<FirstRunBody>,
) -> ApiResult<Json<Value>> {
    if auth.couple_id.is_some() {
        return Err(ApiError::conflict("already_paired"));
    }
    let character = body.character.trim().to_lowercase();
    if !CHARACTERS.contains(&character.as_str()) {
        return Err(ApiError::bad_request("invalid_bird"));
    }
    let house_name = body
        .house_name
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    if house_name
        .as_deref()
        .is_some_and(|s| s.chars().count() > 40)
    {
        return Err(ApiError::bad_request("invalid_house_name"));
    }
    let surprise = body
        .surprise
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    if surprise.as_deref().is_some_and(|s| s.chars().count() > 500) {
        return Err(ApiError::bad_request("invalid_surprise"));
    }
    sqlx::query("UPDATE users SET character=$2, house_name=$3, first_surprise=$4 WHERE id=$1")
        .bind(auth.user_id)
        .bind(&character)
        .bind(&house_name)
        .bind(&surprise)
        .execute(&state.pool)
        .await?;
    Ok(Json(json!({
        "character": character,
        "house_name": house_name,
        "surprise": surprise.is_some(),
    })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CharacterBody {
    pub character: String,
}

/// Change the character shown on Home and Profile. Allowed at any time,
/// paired or not; the partner sees the new pick on the next refresh.
pub async fn set_character(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<CharacterBody>,
) -> ApiResult<Json<Value>> {
    let character = body.character.trim().to_lowercase();
    if !CHARACTERS.contains(&character.as_str()) {
        return Err(ApiError::bad_request("invalid_bird"));
    }
    sqlx::query("UPDATE users SET character=$2 WHERE id=$1")
        .bind(auth.user_id)
        .bind(&character)
        .execute(&state.pool)
        .await?;
    if let Some(couple_id) = auth.couple_id {
        state.notify_partner(couple_id, auth.user_id, "character", character.clone());
    }
    Ok(Json(json!({ "character": character })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AnniversaryBody {
    /// yyyy-mm-dd; null clears back to the day the house was made.
    pub date: Option<NaiveDate>,
}

/// Set or clear the couple's anniversary. Either partner may edit.
pub async fn set_anniversary(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<AnniversaryBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    if let Some(d) = body.date {
        if d > auth.today(&state.config) {
            return Err(ApiError::bad_request("invalid_date"));
        }
    }
    sqlx::query("UPDATE couples SET anniversary=$2 WHERE id=$1")
        .bind(couple_id)
        .bind(body.date)
        .execute(&state.pool)
        .await?;
    Ok(Json(json!({ "anniversary": body.date })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ChangePasswordBody {
    pub current_password: String,
    pub new_password: String,
}

/// Change the password while signed in. Other sessions are revoked; the
/// caller's session family stays valid.
pub async fn change_password(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<ChangePasswordBody>,
) -> ApiResult<Json<Value>> {
    let hash: String = sqlx::query_scalar("SELECT password_hash FROM users WHERE id=$1")
        .bind(auth.user_id)
        .fetch_one(&state.pool)
        .await?;
    if !verify_secret_async(body.current_password, hash).await {
        return Err(ApiError::unauthorized());
    }
    if !security::valid_password(&body.new_password) {
        return Err(ApiError::bad_request("weak_password"));
    }
    let password_hash = hash_secret_async(body.new_password).await?;
    sqlx::query("UPDATE users SET password_hash=$2 WHERE id=$1")
        .bind(auth.user_id)
        .bind(&password_hash)
        .execute(&state.pool)
        .await?;
    sqlx::query(
        "UPDATE sessions SET revoked_at=now(), revoked_reason='password_change'
         WHERE user_id=$1 AND family_id <> $2 AND revoked_at IS NULL",
    )
    .bind(auth.user_id)
    .bind(auth.family_id)
    .execute(&state.pool)
    .await?;
    Ok(Json(json!({ "ok": true })))
}

/// Unlink: ends the house for both and deletes everything shared in it.
/// The two members keep their accounts and can create or join a new house.
pub async fn pairing_unlink(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    // Best effort: the wake-up task looks the token up before the rows go.
    state.notify_partner(couple_id, auth.user_id, "unlink", couple_id.to_string());
    crate::house::wipe_house(&state, couple_id).await?;
    Ok(Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DeleteMeBody {
    pub password: String,
}

/// Delete my account. Refused while I still have a house (unlink first):
/// deleting must never silently wipe a partner's house.
pub async fn delete_me(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<DeleteMeBody>,
) -> ApiResult<Json<Value>> {
    if auth.house_id.is_some() {
        return Err(ApiError::conflict("unlink_first"));
    }
    let hash: String = sqlx::query_scalar("SELECT password_hash FROM users WHERE id=$1")
        .bind(auth.user_id)
        .fetch_one(&state.pool)
        .await?;
    if !verify_secret_async(body.password, hash).await {
        return Err(ApiError::unauthorized());
    }
    let mut tx = state.pool.begin().await?;
    for sql in [
        "DELETE FROM push_tokens WHERE user_id=$1",
        "DELETE FROM sessions WHERE user_id=$1",
        "DELETE FROM pairing_codes WHERE creator_id=$1",
        "DELETE FROM couple_members WHERE user_id=$1",
        "DELETE FROM game_turns WHERE player_id=$1",
        "DELETE FROM canvas_events WHERE author_id=$1",
        "DELETE FROM spark_answers WHERE user_id=$1",
        "DELETE FROM quiz_answers WHERE user_id=$1",
        "DELETE FROM users WHERE id=$1",
    ] {
        sqlx::query(sql)
            .bind(auth.user_id)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;
    security::audit("account_delete", auth.user_id, "success");
    Ok(Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TimezoneBody {
    /// IANA name, or null to clear (falls back to the fixed offset).
    pub timezone: Option<String>,
}

/// Set my timezone. The couple day is the earlier of the two partners'
/// local dates, so it flips only after both midnights (streak.rs).
pub async fn set_timezone(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<TimezoneBody>,
) -> ApiResult<Json<Value>> {
    let timezone = match &body.timezone {
        None => None,
        Some(tz) => Some(
            crate::streak::valid_timezone(tz)
                .ok_or_else(|| ApiError::bad_request("invalid_timezone"))?,
        ),
    };
    sqlx::query("UPDATE users SET timezone = $2 WHERE id = $1")
        .bind(auth.user_id)
        .bind(&timezone)
        .execute(&state.pool)
        .await?;
    Ok(Json(json!({ "timezone": timezone })))
}

async fn insert_pairing_code(
    state: &AppState,
    couple_id: Uuid,
    creator_id: Uuid,
) -> ApiResult<Value> {
    let code = security::new_pairing_code();
    let expires = Utc::now() + chrono::Duration::hours(24);
    sqlx::query(
        "INSERT INTO pairing_codes (id, couple_id, creator_id, code_hash, expires_at)
         VALUES ($1,$2,$3,$4,$5)",
    )
    .bind(Uuid::new_v4())
    .bind(couple_id)
    .bind(creator_id)
    .bind(security::token_hash(&code))
    .bind(expires)
    .execute(&state.pool)
    .await?;
    Ok(json!({ "code": code, "expires_at": expires }))
}

pub async fn pairing_create(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<(StatusCode, Json<Value>)> {
    if auth.house_id.is_some() {
        return Err(ApiError::conflict("already_has_house"));
    }
    let couple_id = Uuid::new_v4();
    // The house name chosen in first-run rides on the account until the
    // house exists; the creator's name lives on the new house from here.
    let pending_house: Option<String> =
        sqlx::query_scalar("SELECT house_name FROM users WHERE id=$1")
            .bind(auth.user_id)
            .fetch_one(&state.pool)
            .await?;
    let mut tx = state.pool.begin().await?;
    sqlx::query("INSERT INTO couples (id, house_name) VALUES ($1,$2)")
        .bind(couple_id)
        .bind(&pending_house)
        .execute(&mut *tx)
        .await?;
    sqlx::query("INSERT INTO couple_members (couple_id, user_id, active) VALUES ($1,$2,true)")
        .bind(couple_id)
        .bind(auth.user_id)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    let body = insert_pairing_code(&state, couple_id, auth.user_id).await?;
    Ok((StatusCode::CREATED, Json(body)))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct JoinBody {
    pub code: String,
}

pub async fn pairing_join(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    auth: AuthUser,
    Json(body): Json<JoinBody>,
) -> ApiResult<Json<Value>> {
    let ip = client_ip(&state, &headers, addr);
    // Audit H1: 5 join attempts per 15 minutes per IP.
    state.rate_limit(&format!("join:{ip}"), 5, 900)?;
    // A house opened from the pairing screen holds one member and is not a
    // pair yet, so it must not read as already paired: the screen creates
    // your own house before you can type your partner's code.
    let has_partner = match auth.house_id {
        Some(house) => {
            let members: i64 =
                sqlx::query_scalar("SELECT count(*) FROM couple_members WHERE couple_id=$1")
                    .bind(house)
                    .fetch_one(&state.pool)
                    .await?;
            members >= 2
        }
        None => false,
    };
    if has_partner {
        return Err(ApiError::conflict("already_paired"));
    }
    let code = security::normalise_code(&body.code);
    let row: Option<(Uuid, Uuid, Uuid, DateTime<Utc>, Option<DateTime<Utc>>, i32)> =
        sqlx::query_as(
            "SELECT id, couple_id, creator_id, expires_at, used_at, failed_attempts
             FROM pairing_codes WHERE code_hash=$1",
        )
        .bind(security::token_hash(&code))
        .fetch_optional(&state.pool)
        .await?;
    // One generic error for every failure mode: no oracle for guessing.
    let invalid = || ApiError::bad_request("invalid_code");
    let Some((code_id, couple_id, creator_id, expires, used_at, failed)) = row else {
        return Err(invalid());
    };
    // Leaving your own house for a partner's is the point of this call, so
    // only a real pair is refused for holding a different house.
    let unusable = used_at.is_some()
        || expires <= Utc::now()
        || failed >= 20
        || creator_id == auth.user_id
        || (has_partner && auth.house_id.is_some_and(|h| h != couple_id));
    if unusable {
        sqlx::query("UPDATE pairing_codes SET failed_attempts = failed_attempts + 1 WHERE id=$1")
            .bind(code_id)
            .execute(&state.pool)
            .await?;
        return Err(invalid());
    }
    // A house holds exactly two members; a returning member is fine.
    let members: i64 = sqlx::query_scalar("SELECT count(*) FROM couple_members WHERE couple_id=$1")
        .bind(couple_id)
        .fetch_one(&state.pool)
        .await?;
    if members >= 2 && auth.house_id != Some(couple_id) {
        return Err(invalid());
    }
    // Single-use, atomically: code claim, membership moves and activation
    // commit together or not at all.
    let mut tx = state.pool.begin().await?;
    let claimed =
        sqlx::query("UPDATE pairing_codes SET used_at=now() WHERE id=$1 AND used_at IS NULL")
            .bind(code_id)
            .execute(&mut *tx)
            .await?;
    if claimed.rows_affected() == 0 {
        return Err(invalid());
    }
    sqlx::query("DELETE FROM couple_members WHERE user_id=$1 AND couple_id <> $2")
        .bind(auth.user_id)
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    // The abandoned house (the one the pairing screen opened) must not keep
    // an invite alive: joining it later would land someone in an empty pair.
    sqlx::query("DELETE FROM pairing_codes WHERE creator_id=$1 AND couple_id <> $2")
        .bind(auth.user_id)
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    // Drop the empty houses left behind: no members and no invite.
    sqlx::query(
        "DELETE FROM couples c WHERE c.id <> $1
           AND NOT EXISTS (SELECT 1 FROM couple_members m WHERE m.couple_id = c.id)
           AND NOT EXISTS (SELECT 1 FROM pairing_codes p WHERE p.couple_id = c.id)",
    )
    .bind(couple_id)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO couple_members (couple_id, user_id, active) VALUES ($1,$2,true)
         ON CONFLICT (couple_id, user_id) DO UPDATE SET active=true",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .execute(&mut *tx)
    .await?;
    // Reconnect restores the same house for both sides.
    sqlx::query("UPDATE couple_members SET active=true WHERE couple_id=$1")
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    // A house named by the joining partner is used when the creator left it
    // blank. A name already on the house stays.
    let joining_house: Option<String> =
        sqlx::query_scalar("SELECT house_name FROM users WHERE id=$1")
            .bind(auth.user_id)
            .fetch_one(&mut *tx)
            .await?;
    sqlx::query("UPDATE couples SET house_name = COALESCE(house_name, $2) WHERE id=$1")
        .bind(couple_id)
        .bind(&joining_house)
        .execute(&mut *tx)
        .await?;
    // Deliver the first-run surprises of both partners as love notes, once
    // the two accounts share the house. A pending surprise is cleared after
    // it lands so a later re-pair does not send it again.
    let pending: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT u.id, u.first_surprise FROM users u
         JOIN couple_members m ON m.user_id = u.id
         WHERE m.couple_id = $1 AND u.first_surprise IS NOT NULL
           AND btrim(u.first_surprise) <> ''",
    )
    .bind(couple_id)
    .fetch_all(&mut *tx)
    .await?;
    for (author_id, body) in pending {
        sqlx::query("INSERT INTO love_notes (id, couple_id, author_id, body) VALUES ($1,$2,$3,$4)")
            .bind(Uuid::new_v4())
            .bind(couple_id)
            .bind(author_id)
            .bind(&body)
            .execute(&mut *tx)
            .await?;
        sqlx::query("UPDATE users SET first_surprise=NULL WHERE id=$1")
            .bind(author_id)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;
    security::audit("pairing_join", auth.user_id, "success");
    state.notify_partner(couple_id, auth.user_id, "pairing", couple_id.to_string());
    Ok(Json(json!({ "paired": true })))
}

/// Regenerate: old code inert, both sides disconnected, no data loss.
/// The partner reconnects with the new code and both reactivate.
pub async fn pairing_regenerate(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth
        .house_id
        .ok_or_else(|| ApiError::forbidden("not_paired"))?;
    let mut tx = state.pool.begin().await?;
    sqlx::query("UPDATE pairing_codes SET used_at=now() WHERE couple_id=$1 AND used_at IS NULL")
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    sqlx::query("UPDATE couple_members SET active=false WHERE couple_id=$1")
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    let body = insert_pairing_code(&state, couple_id, auth.user_id).await?;
    Ok(Json(body))
}

// ---------- content / spark / quizzes ----------

async fn todays_spark(state: &AppState, today: NaiveDate) -> ApiResult<(String, String)> {
    let sparks: Vec<(String, String)> =
        sqlx::query_as("SELECT id, prompt FROM sparks WHERE active ORDER BY sort, id")
            .fetch_all(&state.pool)
            .await?;
    if sparks.is_empty() {
        return Err(ApiError::internal());
    }
    let idx = (today.num_days_from_ce() as usize) % sparks.len();
    Ok(sparks.into_iter().nth(idx).unwrap())
}

pub async fn spark_today(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let today = auth.today(&state.config);
    let (spark_id, prompt) = todays_spark(&state, today).await?;
    let answers: Vec<(Uuid, String)> =
        sqlx::query_as("SELECT user_id, answer FROM spark_answers WHERE couple_id=$1 AND day=$2")
            .bind(couple_id)
            .bind(today)
            .fetch_all(&state.pool)
            .await?;
    let mine = answers
        .iter()
        .find(|(u, _)| *u == auth.user_id)
        .map(|(_, a)| a.clone());
    let partner = answers
        .iter()
        .find(|(u, _)| *u != auth.user_id)
        .map(|(_, a)| a.clone());
    let visible = security::partner_answer_visible(mine.is_some(), partner.is_some());
    Ok(Json(json!({
        "day": today,
        "spark_id": spark_id,
        "prompt": prompt,
        "my_answer": mine,
        "partner_answered": partner.is_some(),
        // Sealed until both are in: not sent at all before that (audit H4).
        "partner_answer": if visible { partner } else { None },
    })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SparkAnswerBody {
    pub answer: String,
}

pub async fn spark_answer(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<SparkAnswerBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let answer = body.answer.trim();
    if answer.is_empty() || answer.chars().count() > 2000 {
        return Err(ApiError::bad_request("invalid_answer"));
    }
    let today = auth.today(&state.config);
    let (spark_id, _) = todays_spark(&state, today).await?;
    let already: bool = sqlx::query_scalar(
        "SELECT EXISTS(SELECT 1 FROM spark_answers WHERE couple_id=$1 AND day=$2 AND user_id=$3)",
    )
    .bind(couple_id)
    .bind(today)
    .bind(auth.user_id)
    .fetch_one(&state.pool)
    .await?;
    sqlx::query(
        "INSERT INTO spark_answers (couple_id, day, spark_id, user_id, answer)
         VALUES ($1,$2,$3,$4,$5)
         ON CONFLICT (couple_id, day, user_id) DO UPDATE SET answer=EXCLUDED.answer",
    )
    .bind(couple_id)
    .bind(today)
    .bind(&spark_id)
    .bind(auth.user_id)
    .bind(answer)
    .execute(&state.pool)
    .await?;
    maybe_advance_streak(&state, couple_id, today).await?;
    crate::economy::on_spark_answered(&state, couple_id, today).await?;
    if !already {
        state.notify_partner(couple_id, auth.user_id, "spark", today.to_string());
    }
    spark_today(State(state), auth).await
}

fn answers_vec(v: &Value) -> Vec<i64> {
    v.as_array()
        .map(|a| a.iter().filter_map(|x| x.as_i64()).collect())
        .unwrap_or_default()
}

pub async fn quiz_list(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let packs: Vec<(String, String, i32, Value)> = sqlx::query_as(
        "SELECT id, title, version, questions FROM content_packs WHERE active ORDER BY sort, id",
    )
    .fetch_all(&state.pool)
    .await?;
    // One read for every answer of this couple, not one query per pack.
    let answers: Vec<(String, Uuid, Value)> =
        sqlx::query_as("SELECT pack_id, user_id, answers FROM quiz_answers WHERE couple_id=$1")
            .bind(couple_id)
            .fetch_all(&state.pool)
            .await?;
    let mut out = Vec::new();
    for (id, title, version, questions) in packs {
        let mine = answers
            .iter()
            .find(|(p, u, _)| *p == id && *u == auth.user_id)
            .map(|(_, _, a)| answers_vec(a));
        let partner = answers
            .iter()
            .find(|(p, u, _)| *p == id && *u != auth.user_id)
            .map(|(_, _, a)| answers_vec(a));
        let in_sync = match (&mine, &partner) {
            (Some(m), Some(p)) => security::in_sync_percent(m, p),
            _ => None,
        };
        out.push(json!({
            "id": id, "title": title, "version": version,
            "question_count": questions.as_array().map(|q| q.len()).unwrap_or(0),
            "my_done": mine.is_some(),
            "partner_done": partner.is_some(),
            "in_sync_percent": in_sync,
        }));
    }
    Ok(Json(
        json!({ "packs": out, "can_generate": state.ai.is_some() }),
    ))
}

pub async fn quiz_get(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let pack: Option<(String, i32, Value)> = sqlx::query_as(
        "SELECT title, version, questions FROM content_packs WHERE id=$1 AND active",
    )
    .bind(&id)
    .fetch_optional(&state.pool)
    .await?;
    let (title, version, questions) = pack.ok_or_else(ApiError::not_found)?;
    let rows: Vec<(Uuid, Value)> = sqlx::query_as(
        "SELECT user_id, answers FROM quiz_answers WHERE couple_id=$1 AND pack_id=$2",
    )
    .bind(couple_id)
    .bind(&id)
    .fetch_all(&state.pool)
    .await?;
    let mine = rows
        .iter()
        .find(|(u, _)| *u == auth.user_id)
        .map(|(_, a)| answers_vec(a));
    let partner = rows
        .iter()
        .find(|(u, _)| *u != auth.user_id)
        .map(|(_, a)| answers_vec(a));
    let visible = security::partner_answer_visible(mine.is_some(), partner.is_some());
    Ok(Json(json!({
        "id": id, "title": title, "version": version, "questions": questions,
        "my_answers": mine,
        "partner_done": partner.is_some(),
        "partner_answers": if visible { partner.clone() } else { None },
        "in_sync_percent": if visible {
            match (&mine, &partner) { (Some(m), Some(p)) => security::in_sync_percent(m, p), _ => None }
        } else { None },
    })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct QuizAnswerBody {
    pub answers: Vec<i64>,
}

pub async fn quiz_answer(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<QuizAnswerBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let questions: Option<Value> =
        sqlx::query_scalar("SELECT questions FROM content_packs WHERE id=$1 AND active")
            .bind(&id)
            .fetch_optional(&state.pool)
            .await?;
    let questions = questions.ok_or_else(ApiError::not_found)?;
    let qs = questions.as_array().cloned().unwrap_or_default();
    if body.answers.len() != qs.len() {
        return Err(ApiError::bad_request("invalid_answers"));
    }
    for (choice, q) in body.answers.iter().zip(&qs) {
        let options = q["options"].as_array().map(|o| o.len() as i64).unwrap_or(0);
        if *choice < 0 || *choice >= options {
            return Err(ApiError::bad_request("invalid_answers"));
        }
    }
    let already: bool = sqlx::query_scalar(
        "SELECT EXISTS(SELECT 1 FROM quiz_answers WHERE couple_id=$1 AND pack_id=$2 AND user_id=$3)",
    )
    .bind(couple_id)
    .bind(&id)
    .bind(auth.user_id)
    .fetch_one(&state.pool)
    .await?;
    sqlx::query(
        "INSERT INTO quiz_answers (couple_id, pack_id, user_id, answers) VALUES ($1,$2,$3,$4)
         ON CONFLICT (couple_id, pack_id, user_id) DO UPDATE SET answers=EXCLUDED.answers",
    )
    .bind(couple_id)
    .bind(&id)
    .bind(auth.user_id)
    .bind(serde_json::to_value(&body.answers).unwrap())
    .execute(&state.pool)
    .await?;
    if !already {
        state.notify_partner(couple_id, auth.user_id, "quiz", id.clone());
    }
    quiz_get(State(state), auth, Path(id)).await
}

// ---------- streak ----------

pub async fn streak_get(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let s = load_streak(&state, couple_id).await?;
    Ok(Json(streak_json(&s, auth.today(&state.config))))
}

pub async fn streak_repair(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let today = auth.today(&state.config);
    let spark_count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM spark_answers WHERE couple_id=$1 AND day=$2")
            .bind(couple_id)
            .bind(today)
            .fetch_one(&state.pool)
            .await?;
    // One shared action today: canvas, quiz, love note, or game turn
    // from either partner, inside the couple day (both timezones).
    let day_start_utc = auth.today_start_utc(&state.config);
    let shared: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM canvas_events WHERE couple_id=$1 AND day=$2)
              + (SELECT count(*) FROM quiz_answers WHERE couple_id=$1 AND created_at >= $3)
              + (SELECT count(*) FROM love_notes WHERE couple_id=$1 AND created_at >= $3)
              + (SELECT count(*) FROM game_turns WHERE couple_id=$1 AND created_at >= $3)",
    )
    .bind(couple_id)
    .bind(today)
    .bind(day_start_utc)
    .fetch_one(&state.pool)
    .await?;
    let s = load_streak(&state, couple_id).await?;
    let repaired = s
        .complete_repair(today, spark_count >= 2, shared > 0)
        .map_err(|_| ApiError::bad_request("repair_not_ready"))?;
    save_streak(&state, couple_id, &repaired).await?;
    crate::economy::on_streak_changed(&state, couple_id, today).await?;
    Ok(Json(streak_json(&repaired, today)))
}

// ---------- push ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PushBody {
    pub token: String,
    pub platform: Option<String>,
}

pub async fn push_register(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<PushBody>,
) -> ApiResult<Json<Value>> {
    if body.token.is_empty() || body.token.len() > 4096 {
        return Err(ApiError::bad_request("invalid_token"));
    }
    sqlx::query(
        "INSERT INTO push_tokens (user_id, token, platform) VALUES ($1,$2,$3)
         ON CONFLICT (user_id) DO UPDATE SET token=EXCLUDED.token,
             platform=EXCLUDED.platform, updated_at=now()",
    )
    .bind(auth.user_id)
    .bind(&body.token)
    .bind(body.platform.as_deref().unwrap_or("android"))
    .execute(&state.pool)
    .await?;
    // Sending lives in push.rs; payloads are type + opaque id only
    // (audit M2). Disabled gracefully when no service account is set.
    Ok(Json(json!({ "ok": true })))
}

/// Sign out: drop this device's token so a signed-out phone stops
/// receiving wake-ups for the previous account.
pub async fn push_unregister(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    sqlx::query("DELETE FROM push_tokens WHERE user_id=$1")
        .bind(auth.user_id)
        .execute(&state.pool)
        .await?;
    Ok(Json(json!({ "ok": true })))
}
