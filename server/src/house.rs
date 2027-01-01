//! House features: love notes, plans, bucket list, memories, media
//! presigning, games state/turns. Couple isolation rule (audit H4):
//! every query filters by the couple_id from the session; an id from
//! another couple is indistinguishable from a missing id (404).
//! Partner wake-ups go through AppState::notify_partner (type + opaque
//! id only, audit M2).
use crate::error::{ApiError, ApiResult};
use crate::media;
use crate::{AppState, AuthUser, WsEnvelope};
use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::Json;
use chrono::{DateTime, NaiveDate, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

// SQL below is built with format! only to splice const column lists
// (PLAN_COLS etc.); all values are bound parameters, never interpolated.
use sqlx::AssertSqlSafe;

// ---------- helpers ----------

fn parse_id(raw: &str) -> ApiResult<Uuid> {
    raw.parse().map_err(|_| ApiError::not_found())
}

#[derive(Deserialize)]
pub struct ListQuery {
    pub limit: Option<i64>,
    pub status: Option<String>,
    pub kind: Option<String>,
    pub after_seq: Option<i32>,
}

fn limit(q: &ListQuery, default: i64, max: i64) -> i64 {
    q.limit.unwrap_or(default).clamp(1, max)
}

fn req_text(s: &str, max: usize, code: &'static str) -> ApiResult<String> {
    let t = s.trim();
    if t.is_empty() || t.chars().count() > max {
        return Err(ApiError::bad_request(code));
    }
    Ok(t.to_string())
}

fn opt_text(s: &Option<String>, max: usize, code: &'static str) -> ApiResult<Option<String>> {
    match s {
        None => Ok(None),
        Some(v) => {
            let t = v.trim();
            if t.is_empty() {
                Ok(None)
            } else if t.chars().count() > max {
                Err(ApiError::bad_request(code))
            } else {
                Ok(Some(t.to_string()))
            }
        }
    }
}

async fn partner_id(state: &AppState, couple_id: Uuid, me: Uuid) -> ApiResult<Option<Uuid>> {
    let row: Option<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM couple_members WHERE couple_id = $1 AND user_id <> $2",
    )
    .bind(couple_id)
    .bind(me)
    .fetch_optional(&state.pool)
    .await?;
    Ok(row)
}

/// The partner, for actions that need one (starting a server-refereed game).
pub(crate) async fn require_partner(
    state: &AppState,
    couple_id: Uuid,
    me: Uuid,
) -> ApiResult<Uuid> {
    partner_id(state, couple_id, me)
        .await?
        .ok_or_else(|| ApiError::bad_request("no_partner"))
}

// ---------- love notes ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct NoteBody {
    pub body: String,
}

fn note_json(row: &(Uuid, Uuid, String, Option<DateTime<Utc>>, DateTime<Utc>), me: Uuid) -> Value {
    json!({
        "id": row.0,
        "author_id": row.1,
        "mine": row.1 == me,
        "body": row.2,
        "read_at": row.3,
        "created_at": row.4,
    })
}

pub async fn notes_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<NoteBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    state.rate_limit(&format!("notes:{}", auth.user_id), 60, 3600)?;
    let text = req_text(&body.body, 2000, "invalid_note")?;
    let id = Uuid::new_v4();
    let row: (Uuid, Uuid, String, Option<DateTime<Utc>>, DateTime<Utc>) = sqlx::query_as(
        "INSERT INTO love_notes (id, couple_id, author_id, body) VALUES ($1,$2,$3,$4)
         RETURNING id, author_id, body, read_at, created_at",
    )
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(&text)
    .fetch_one(&state.pool)
    .await?;
    state.notify_partner(couple_id, auth.user_id, "note", id.to_string());
    crate::economy::on_note(
        &state,
        couple_id,
        auth.user_id,
        id,
        auth.today(&state.config),
    )
    .await?;
    Ok((StatusCode::CREATED, Json(note_json(&row, auth.user_id))))
}

pub async fn notes_list(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let rows: Vec<(Uuid, Uuid, String, Option<DateTime<Utc>>, DateTime<Utc>)> = sqlx::query_as(
        "SELECT id, author_id, body, read_at, created_at FROM love_notes
         WHERE couple_id = $1 ORDER BY created_at DESC LIMIT $2",
    )
    .bind(couple_id)
    .bind(limit(&q, 50, 200))
    .fetch_all(&state.pool)
    .await?;
    let notes: Vec<Value> = rows.iter().map(|r| note_json(r, auth.user_id)).collect();
    Ok(Json(json!({ "notes": notes })))
}

/// Partner marks a note read (idempotent). Own notes cannot be marked.
pub async fn notes_read(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let row: Option<(Uuid, Uuid, String, Option<DateTime<Utc>>, DateTime<Utc>)> = sqlx::query_as(
        "UPDATE love_notes SET read_at = coalesce(read_at, now())
         WHERE id = $1 AND couple_id = $2 AND author_id <> $3
         RETURNING id, author_id, body, read_at, created_at",
    )
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .fetch_optional(&state.pool)
    .await?;
    match row {
        Some(r) => Ok(Json(note_json(&r, auth.user_id))),
        None => Err(ApiError::not_found()),
    }
}

/// Only the author deletes their note.
pub async fn notes_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let deleted =
        sqlx::query("DELETE FROM love_notes WHERE id = $1 AND couple_id = $2 AND author_id = $3")
            .bind(id)
            .bind(couple_id)
            .bind(auth.user_id)
            .execute(&state.pool)
            .await?;
    if deleted.rows_affected() == 0 {
        return Err(ApiError::not_found());
    }
    Ok(Json(json!({ "ok": true })))
}

// ---------- plans ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PlanBody {
    pub title: String,
    pub notes: Option<String>,
    pub location: Option<String>,
    pub starts_at: DateTime<Utc>,
    pub ends_at: Option<DateTime<Utc>>,
    /// planned | done | cancelled. Omitted on replace = keep current.
    pub status: Option<String>,
}

type PlanRow = (
    Uuid,
    Uuid,
    String,
    Option<String>,
    Option<String>,
    DateTime<Utc>,
    Option<DateTime<Utc>>,
    String,
    DateTime<Utc>,
    DateTime<Utc>,
);

const PLAN_COLS: &str =
    "id, author_id, title, notes, location, starts_at, ends_at, status, created_at, updated_at";

fn plan_json(r: &PlanRow, me: Uuid) -> Value {
    json!({
        "id": r.0, "author_id": r.1, "mine": r.1 == me, "title": r.2,
        "notes": r.3, "location": r.4, "starts_at": r.5, "ends_at": r.6,
        "status": r.7, "created_at": r.8, "updated_at": r.9,
    })
}

fn validate_plan(
    body: &PlanBody,
) -> ApiResult<(String, Option<String>, Option<String>, Option<String>)> {
    let title = req_text(&body.title, 200, "invalid_plan")?;
    let notes = opt_text(&body.notes, 2000, "invalid_plan")?;
    let location = opt_text(&body.location, 200, "invalid_plan")?;
    if body.ends_at.is_some_and(|e| e < body.starts_at) {
        return Err(ApiError::bad_request("invalid_plan"));
    }
    let status = match body.status.as_deref() {
        None => None,
        Some(s @ ("planned" | "done" | "cancelled")) => Some(s.to_string()),
        Some(_) => return Err(ApiError::bad_request("invalid_status")),
    };
    Ok((title, notes, location, status))
}

pub async fn plans_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<PlanBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let (title, notes, location, status) = validate_plan(&body)?;
    let id = Uuid::new_v4();
    let row: PlanRow = sqlx::query_as(AssertSqlSafe(format!(
        "INSERT INTO plans (id, couple_id, author_id, title, notes, location, starts_at, ends_at, status)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING {PLAN_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(&title)
    .bind(&notes)
    .bind(&location)
    .bind(body.starts_at)
    .bind(body.ends_at)
    .bind(status.as_deref().unwrap_or("planned"))
    .fetch_one(&state.pool)
    .await?;
    state.notify_partner(couple_id, auth.user_id, "plan", id.to_string());
    Ok((StatusCode::CREATED, Json(plan_json(&row, auth.user_id))))
}

pub async fn plans_list(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    if let Some(s) = q.status.as_deref() {
        if !matches!(s, "planned" | "done" | "cancelled") {
            return Err(ApiError::bad_request("invalid_status"));
        }
    }
    let rows: Vec<PlanRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {PLAN_COLS} FROM plans WHERE couple_id = $1
           AND ($2::text IS NULL OR status = $2)
         ORDER BY starts_at ASC LIMIT $3"
    )))
    .bind(couple_id)
    .bind(&q.status)
    .bind(limit(&q, 50, 200))
    .fetch_all(&state.pool)
    .await?;
    let plans: Vec<Value> = rows.iter().map(|r| plan_json(r, auth.user_id)).collect();
    Ok(Json(json!({ "plans": plans })))
}

pub async fn plans_get(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let row: Option<PlanRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {PLAN_COLS} FROM plans WHERE id = $1 AND couple_id = $2"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    row.map(|r| Json(plan_json(&r, auth.user_id)))
        .ok_or_else(ApiError::not_found)
}

/// Full replace of editable fields (null clears notes/location/ends_at);
/// status omitted keeps the current status. Either partner may edit.
pub async fn plans_replace(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<PlanBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let (title, notes, location, status) = validate_plan(&body)?;
    let prev: Option<(String,)> =
        sqlx::query_as("SELECT status FROM plans WHERE id=$1 AND couple_id=$2")
            .bind(id)
            .bind(couple_id)
            .fetch_optional(&state.pool)
            .await?;
    let row: Option<PlanRow> = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE plans SET title=$3, notes=$4, location=$5, starts_at=$6, ends_at=$7,
                status=coalesce($8, status), updated_at=now()
         WHERE id=$1 AND couple_id=$2 RETURNING {PLAN_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(&title)
    .bind(&notes)
    .bind(&location)
    .bind(body.starts_at)
    .bind(body.ends_at)
    .bind(&status)
    .fetch_optional(&state.pool)
    .await?;
    let row = row.ok_or_else(ApiError::not_found)?;
    let previous = prev.map(|p| p.0).unwrap_or_default();
    if previous != row.7 {
        crate::economy::on_plan_status(&state, couple_id, id, &previous, &row.7).await?;
        if row.7 == "done" {
            crate::economy::on_plan_done(
                &state,
                couple_id,
                id,
                auth.user_id,
                auth.today(&state.config),
            )
            .await?;
        }
    }
    Ok(Json(plan_json(&row, auth.user_id)))
}

pub async fn plans_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    crate::economy::on_plan_deleted(&state, couple_id, id).await?;
    let deleted = sqlx::query("DELETE FROM plans WHERE id = $1 AND couple_id = $2")
        .bind(id)
        .bind(couple_id)
        .execute(&state.pool)
        .await?;
    if deleted.rows_affected() == 0 {
        return Err(ApiError::not_found());
    }
    Ok(Json(json!({ "ok": true })))
}

// ---------- bucket list ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BucketBody {
    pub title: String,
    pub notes: Option<String>,
    pub target_date: Option<NaiveDate>,
    /// Replace only: omitted keeps current done state.
    pub done: Option<bool>,
}

type BucketRow = (
    Uuid,
    Uuid,
    String,
    Option<String>,
    Option<NaiveDate>,
    Option<DateTime<Utc>>,
    Option<Uuid>,
    DateTime<Utc>,
    DateTime<Utc>,
);

const BUCKET_COLS: &str =
    "id, author_id, title, notes, target_date, done_at, done_by, created_at, updated_at";

fn bucket_json(r: &BucketRow, me: Uuid) -> Value {
    json!({
        "id": r.0, "author_id": r.1, "mine": r.1 == me, "title": r.2,
        "notes": r.3, "target_date": r.4, "done": r.5.is_some(),
        "done_at": r.5, "done_by": r.6, "created_at": r.7, "updated_at": r.8,
    })
}

pub async fn bucket_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<BucketBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let title = req_text(&body.title, 200, "invalid_bucket_item")?;
    let notes = opt_text(&body.notes, 2000, "invalid_bucket_item")?;
    let id = Uuid::new_v4();
    let row: BucketRow = sqlx::query_as(AssertSqlSafe(format!(
        "INSERT INTO bucket_items (id, couple_id, author_id, title, notes, target_date)
         VALUES ($1,$2,$3,$4,$5,$6) RETURNING {BUCKET_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(&title)
    .bind(&notes)
    .bind(body.target_date)
    .fetch_one(&state.pool)
    .await?;
    state.notify_partner(couple_id, auth.user_id, "bucket", id.to_string());
    Ok((StatusCode::CREATED, Json(bucket_json(&row, auth.user_id))))
}

pub async fn bucket_list(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let rows: Vec<BucketRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {BUCKET_COLS} FROM bucket_items WHERE couple_id = $1
         ORDER BY (done_at IS NOT NULL), target_date NULLS LAST, created_at ASC LIMIT $2"
    )))
    .bind(couple_id)
    .bind(limit(&q, 100, 200))
    .fetch_all(&state.pool)
    .await?;
    let items: Vec<Value> = rows.iter().map(|r| bucket_json(r, auth.user_id)).collect();
    Ok(Json(json!({ "items": items })))
}

/// Full replace of title/notes/target_date (null clears); done omitted
/// keeps state, done=true stamps done_at/done_by once, done=false clears.
pub async fn bucket_replace(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<BucketBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let title = req_text(&body.title, 200, "invalid_bucket_item")?;
    let notes = opt_text(&body.notes, 2000, "invalid_bucket_item")?;
    let row: Option<BucketRow> = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE bucket_items SET title=$3, notes=$4, target_date=$5,
            done_at = CASE WHEN $6 IS NULL THEN done_at
                           WHEN $6 THEN coalesce(done_at, now()) ELSE NULL END,
            done_by = CASE WHEN $6 IS NULL THEN done_by
                           WHEN $6 THEN coalesce(done_by, $7) ELSE NULL END,
            updated_at=now()
         WHERE id=$1 AND couple_id=$2 RETURNING {BUCKET_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(&title)
    .bind(&notes)
    .bind(body.target_date)
    .bind(body.done)
    .bind(auth.user_id)
    .fetch_optional(&state.pool)
    .await?;
    row.map(|r| Json(bucket_json(&r, auth.user_id)))
        .ok_or_else(ApiError::not_found)
}

pub async fn bucket_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let deleted = sqlx::query("DELETE FROM bucket_items WHERE id = $1 AND couple_id = $2")
        .bind(id)
        .bind(couple_id)
        .execute(&state.pool)
        .await?;
    if deleted.rows_affected() == 0 {
        return Err(ApiError::not_found());
    }
    Ok(Json(json!({ "ok": true })))
}

// ---------- media ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PresignBody {
    pub content_type: String,
    pub content_length: i64,
}

type MediaRow = (
    Uuid,
    Uuid,
    String,
    String,
    i64,
    String,
    DateTime<Utc>,
    Option<DateTime<Utc>>,
);

const MEDIA_COLS: &str =
    "id, uploader_id, object_key, content_type, content_length, status, created_at, ready_at";

fn media_json(state: &AppState, r: &MediaRow, me: Uuid) -> Value {
    let (download_url, download_expires_at) = match (&state.media, r.5.as_str()) {
        (Some(cfg), "ready") => {
            let now = Utc::now();
            (
                Some(cfg.presign("GET", &r.2, &[], now)),
                Some(now + chrono::Duration::seconds(cfg.presign_ttl_secs as i64)),
            )
        }
        _ => (None, None),
    };
    json!({
        "id": r.0, "uploader_id": r.1, "mine": r.1 == me,
        "content_type": r.3, "content_length": r.4, "status": r.5,
        "created_at": r.6, "ready_at": r.7,
        "download_url": download_url, "download_expires_at": download_expires_at,
    })
}

async fn load_media(state: &AppState, couple_id: Uuid, id: Uuid) -> ApiResult<MediaRow> {
    let row: Option<MediaRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {MEDIA_COLS} FROM media_objects WHERE id = $1 AND couple_id = $2"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    row.ok_or_else(ApiError::not_found)
}

fn media_disabled() -> ApiError {
    ApiError(StatusCode::SERVICE_UNAVAILABLE, "media_disabled")
}

/// Presign one upload: exact key, exact content-length/type in the
/// signature, 5-15 min expiry (audit M1). Rate-limited (audit M7).
pub async fn media_presign_upload(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<PresignBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let cfg = state.media.clone().ok_or_else(media_disabled)?;
    state.rate_limit(&format!("presign:{}", auth.user_id), 30, 3600)?;
    media::validate_upload(&body.content_type, body.content_length)
        .map_err(ApiError::bad_request)?;
    let id = Uuid::new_v4();
    let key = media::MediaConfig::object_key(&couple_id.to_string(), &id.to_string());
    sqlx::query(
        "INSERT INTO media_objects (id, couple_id, uploader_id, object_key, content_type, content_length)
         VALUES ($1,$2,$3,$4,$5,$6)",
    )
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(&key)
    .bind(&body.content_type)
    .bind(body.content_length)
    .execute(&state.pool)
    .await?;
    let now = Utc::now();
    let upload_url = cfg.presign(
        "PUT",
        &key,
        &[
            (
                "content-length".to_string(),
                body.content_length.to_string(),
            ),
            ("content-type".to_string(), body.content_type.clone()),
        ],
        now,
    );
    Ok((
        StatusCode::CREATED,
        Json(json!({
            "media_id": id,
            "upload_url": upload_url,
            "method": "PUT",
            "headers": {
                "content-type": body.content_type,
                "content-length": body.content_length,
            },
            "expires_at": now + chrono::Duration::seconds(cfg.presign_ttl_secs as i64),
        })),
    ))
}

/// After the client PUTs to R2, it calls complete. The server HEADs the
/// object and only marks it ready when size and type match what was
/// presigned (audit M1); a mismatch rejects and deletes the object.
pub async fn media_complete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let cfg = state.media.clone().ok_or_else(media_disabled)?;
    let id = parse_id(&id)?;
    let row = load_media(&state, couple_id, id).await?;
    match row.5.as_str() {
        "ready" => return Ok(Json(media_json(&state, &row, auth.user_id))),
        "rejected" => return Err(ApiError::conflict("upload_mismatch")),
        _ => {}
    }
    let head = object_head(cfg.clone(), row.2.clone()).await;
    let (status, len, ctype) = match head {
        Ok(v) => v,
        Err(_) => return Err(ApiError(StatusCode::BAD_GATEWAY, "media_unreachable")),
    };
    if status == 404 {
        return Err(ApiError::conflict("upload_not_found"));
    }
    if status != 200 {
        return Err(ApiError(StatusCode::BAD_GATEWAY, "media_unreachable"));
    }
    let type_ok = ctype
        .as_deref()
        .map(|t| t.split(';').next().unwrap_or("").trim())
        == Some(row.3.as_str());
    if len != Some(row.4) || !type_ok {
        sqlx::query("UPDATE media_objects SET status='rejected' WHERE id=$1")
            .bind(id)
            .execute(&state.pool)
            .await?;
        object_delete(cfg, row.2.clone()).await;
        return Err(ApiError::conflict("upload_mismatch"));
    }
    let row: MediaRow = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE media_objects SET status='ready', ready_at=now() WHERE id=$1 RETURNING {MEDIA_COLS}"
    )))
    .bind(id)
    .fetch_one(&state.pool)
    .await?;
    Ok(Json(media_json(&state, &row, auth.user_id)))
}

pub async fn media_get(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let row = load_media(&state, couple_id, id).await?;
    Ok(Json(media_json(&state, &row, auth.user_id)))
}

pub async fn media_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let row = load_media(&state, couple_id, id).await?;
    sqlx::query("DELETE FROM media_objects WHERE id=$1 AND couple_id=$2")
        .bind(id)
        .bind(couple_id)
        .execute(&state.pool)
        .await?;
    if let Some(cfg) = state.media.clone() {
        object_delete(cfg, row.2).await;
    }
    Ok(Json(json!({ "ok": true })))
}

async fn object_head(
    cfg: std::sync::Arc<media::MediaConfig>,
    key: String,
) -> Result<(u16, Option<i64>, Option<String>), ()> {
    tokio::task::spawn_blocking(move || {
        let agent = ureq::Agent::config_builder()
            .timeout_global(Some(std::time::Duration::from_secs(10)))
            .http_status_as_error(false)
            .build()
            .new_agent();
        let mut req = agent.head(&cfg.object_url(&key));
        for (k, v) in cfg.signed_headers("HEAD", &key, Utc::now()) {
            req = req.header(&k, &v);
        }
        let resp = req.call().map_err(|_| ())?;
        let len = resp
            .headers()
            .get("content-length")
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.parse().ok());
        let ctype = resp
            .headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok())
            .map(|v| v.to_string());
        Ok((resp.status().as_u16(), len, ctype))
    })
    .await
    .map_err(|_| ())?
}

async fn object_delete(cfg: std::sync::Arc<media::MediaConfig>, key: String) {
    let _ = tokio::task::spawn_blocking(move || {
        let agent = ureq::Agent::config_builder()
            .timeout_global(Some(std::time::Duration::from_secs(10)))
            .http_status_as_error(false)
            .build()
            .new_agent();
        let mut req = agent.delete(&cfg.object_url(&key));
        for (k, v) in cfg.signed_headers("DELETE", &key, Utc::now()) {
            req = req.header(&k, &v);
        }
        let _ = req.call();
    })
    .await;
}

// ---------- memories ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MemoryBody {
    pub title: String,
    pub body: Option<String>,
    pub happened_on: NaiveDate,
    /// Ready media of this couple. Replace: omitted keeps, [] clears.
    pub media_ids: Option<Vec<Uuid>>,
}

type MemoryRow = (
    Uuid,
    Uuid,
    String,
    Option<String>,
    NaiveDate,
    DateTime<Utc>,
    DateTime<Utc>,
);

const MEMORY_COLS: &str = "id, author_id, title, body, happened_on, created_at, updated_at";

async fn validate_media_ids(state: &AppState, couple_id: Uuid, ids: &[Uuid]) -> ApiResult<()> {
    if ids.len() > 20 {
        return Err(ApiError::bad_request("invalid_media"));
    }
    let mut seen = std::collections::HashSet::new();
    for id in ids {
        if !seen.insert(id) {
            return Err(ApiError::bad_request("invalid_media"));
        }
    }
    if ids.is_empty() {
        return Ok(());
    }
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM media_objects
         WHERE id = ANY($1) AND couple_id = $2 AND status = 'ready'",
    )
    .bind(ids)
    .bind(couple_id)
    .fetch_one(&state.pool)
    .await?;
    if count as usize != ids.len() {
        return Err(ApiError::bad_request("invalid_media"));
    }
    Ok(())
}

async fn memory_media_json(
    state: &AppState,
    memory_ids: &[Uuid],
    me: Uuid,
) -> ApiResult<std::collections::HashMap<Uuid, Vec<Value>>> {
    let mut map: std::collections::HashMap<Uuid, Vec<Value>> = std::collections::HashMap::new();
    if memory_ids.is_empty() {
        return Ok(map);
    }
    let rows: Vec<(
        Uuid,
        Uuid,
        Uuid,
        String,
        String,
        i64,
        String,
        DateTime<Utc>,
        Option<DateTime<Utc>>,
    )> = sqlx::query_as(
        "SELECT mm.memory_id, m.id, m.uploader_id, m.object_key, m.content_type,
                m.content_length, m.status, m.created_at, m.ready_at
         FROM memory_media mm JOIN media_objects m ON m.id = mm.media_id
         WHERE mm.memory_id = ANY($1) ORDER BY mm.memory_id, mm.sort, mm.media_id",
    )
    .bind(memory_ids)
    .fetch_all(&state.pool)
    .await?;
    for r in rows {
        let memory_id = r.0;
        let media: MediaRow = (r.1, r.2, r.3, r.4, r.5, r.6, r.7, r.8);
        map.entry(memory_id)
            .or_default()
            .push(media_json(state, &media, me));
    }
    Ok(map)
}

fn memory_json(r: &MemoryRow, me: Uuid, media: Vec<Value>) -> Value {
    json!({
        "id": r.0, "author_id": r.1, "mine": r.1 == me, "title": r.2,
        "body": r.3, "happened_on": r.4, "created_at": r.5, "updated_at": r.6,
        "media": media,
    })
}

pub async fn memories_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<MemoryBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let title = req_text(&body.title, 200, "invalid_memory")?;
    let text = opt_text(&body.body, 5000, "invalid_memory")?;
    let media_ids = body.media_ids.clone().unwrap_or_default();
    validate_media_ids(&state, couple_id, &media_ids).await?;
    let id = Uuid::new_v4();
    let mut tx = state.pool.begin().await?;
    let row: MemoryRow = sqlx::query_as(AssertSqlSafe(format!(
        "INSERT INTO memories (id, couple_id, author_id, title, body, happened_on)
         VALUES ($1,$2,$3,$4,$5,$6) RETURNING {MEMORY_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(&title)
    .bind(&text)
    .bind(body.happened_on)
    .fetch_one(&mut *tx)
    .await?;
    for (i, media_id) in media_ids.iter().enumerate() {
        sqlx::query("INSERT INTO memory_media (memory_id, media_id, sort) VALUES ($1,$2,$3)")
            .bind(id)
            .bind(media_id)
            .bind(i as i32)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;
    let mut media = memory_media_json(&state, &[id], auth.user_id).await?;
    state.notify_partner(couple_id, auth.user_id, "memory", id.to_string());
    crate::economy::on_memory(
        &state,
        couple_id,
        auth.user_id,
        id,
        auth.today(&state.config),
    )
    .await?;
    Ok((
        StatusCode::CREATED,
        Json(memory_json(
            &row,
            auth.user_id,
            media.remove(&id).unwrap_or_default(),
        )),
    ))
}

pub async fn memories_list(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let rows: Vec<MemoryRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {MEMORY_COLS} FROM memories WHERE couple_id = $1
         ORDER BY happened_on DESC, created_at DESC LIMIT $2"
    )))
    .bind(couple_id)
    .bind(limit(&q, 50, 200))
    .fetch_all(&state.pool)
    .await?;
    let ids: Vec<Uuid> = rows.iter().map(|r| r.0).collect();
    let mut media = memory_media_json(&state, &ids, auth.user_id).await?;
    let memories: Vec<Value> = rows
        .iter()
        .map(|r| memory_json(r, auth.user_id, media.remove(&r.0).unwrap_or_default()))
        .collect();
    Ok(Json(json!({ "memories": memories })))
}

pub async fn memories_get(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let row: Option<MemoryRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {MEMORY_COLS} FROM memories WHERE id = $1 AND couple_id = $2"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    let row = row.ok_or_else(ApiError::not_found)?;
    let mut media = memory_media_json(&state, &[id], auth.user_id).await?;
    Ok(Json(memory_json(
        &row,
        auth.user_id,
        media.remove(&id).unwrap_or_default(),
    )))
}

/// Full replace of title/body/happened_on; media_ids omitted keeps the
/// current photos, a list (possibly empty) replaces them. Deleting a
/// memory never deletes the media objects themselves.
pub async fn memories_replace(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<MemoryBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let title = req_text(&body.title, 200, "invalid_memory")?;
    let text = opt_text(&body.body, 5000, "invalid_memory")?;
    if let Some(ids) = &body.media_ids {
        validate_media_ids(&state, couple_id, ids).await?;
    }
    let mut tx = state.pool.begin().await?;
    let row: Option<MemoryRow> = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE memories SET title=$3, body=$4, happened_on=$5, updated_at=now()
         WHERE id=$1 AND couple_id=$2 RETURNING {MEMORY_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(&title)
    .bind(&text)
    .bind(body.happened_on)
    .fetch_optional(&mut *tx)
    .await?;
    let row = row.ok_or_else(ApiError::not_found)?;
    if let Some(ids) = &body.media_ids {
        sqlx::query("DELETE FROM memory_media WHERE memory_id=$1")
            .bind(id)
            .execute(&mut *tx)
            .await?;
        for (i, media_id) in ids.iter().enumerate() {
            sqlx::query("INSERT INTO memory_media (memory_id, media_id, sort) VALUES ($1,$2,$3)")
                .bind(id)
                .bind(media_id)
                .bind(i as i32)
                .execute(&mut *tx)
                .await?;
        }
    }
    tx.commit().await?;
    let mut media = memory_media_json(&state, &[id], auth.user_id).await?;
    Ok(Json(memory_json(
        &row,
        auth.user_id,
        media.remove(&id).unwrap_or_default(),
    )))
}

pub async fn memories_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let mut tx = state.pool.begin().await?;
    let media_ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT mm.media_id FROM memory_media mm JOIN memories m ON m.id = mm.memory_id
         WHERE mm.memory_id = $1 AND m.couple_id = $2",
    )
    .bind(id)
    .bind(couple_id)
    .fetch_all(&mut *tx)
    .await?;
    let deleted = sqlx::query("DELETE FROM memories WHERE id = $1 AND couple_id = $2")
        .bind(id)
        .bind(couple_id)
        .execute(&mut *tx)
        .await?;
    if deleted.rows_affected() == 0 {
        return Err(ApiError::not_found());
    }
    // The memory's photos go with it, like a drawing's PNG does, unless
    // something else in the house still shows them.
    let orphans: Vec<String> = sqlx::query_scalar(
        "DELETE FROM media_objects mo
         WHERE mo.id = ANY($1) AND mo.couple_id = $2
           AND NOT EXISTS (SELECT 1 FROM memory_media mm WHERE mm.media_id = mo.id)
           AND NOT EXISTS (SELECT 1 FROM drawings d WHERE d.media_id = mo.id)
         RETURNING mo.object_key",
    )
    .bind(&media_ids)
    .bind(couple_id)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    if let Some(cfg) = state.media.clone() {
        for key in orphans {
            object_delete(cfg.clone(), key).await;
        }
    }
    Ok(Json(json!({ "ok": true })))
}

// ---------- games ----------

/// Game kinds from the design direction. The server stores state and
/// enforces turns; rules are the client's job.
pub const GAME_KINDS: &[&str] = &[
    "pairfall",
    "2048",
    "block_bloom",
    "charades",
    "tower_together",
    "four_in_a_row",
    "sling_puck",
    "crushwords",
    "find_the_match",
    "chess",
    "dots_and_boxes",
    "number_connect",
    "hangman",
    "table_tennis",
    "darts_301",
    "word_connect",
    "shikaku",
    "battleship",
    "guess_who",
    "maze_chase",
];

const MAX_STATE_BYTES: usize = 32 * 1024;
const MAX_MOVE_BYTES: usize = 8 * 1024;

pub(crate) type GameRow = (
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

pub(crate) const GAME_COLS: &str = "id, kind, status, created_by, current_turn, state, version, \
                         winner_id, is_draw, created_at, updated_at, finished_at";

pub(crate) fn game_json(r: &GameRow, me: Uuid) -> Value {
    // Server-managed games (Battleship, Guess Who, Maze Chase) have no turn
    // this phone can take by opening the board, so my_turn stays false even
    // while current_turn is null.
    let my_turn = r.2 == "active"
        && (r.4 == Some(me)
            || (r.4.is_none()
                && !crate::sealed_games::is_kind(&r.1)
                && !crate::maze::is_kind(&r.1)));
    json!({
        "id": r.0, "kind": r.1, "status": r.2, "created_by": r.3,
        "mine": r.3 == me, "current_turn": r.4,
        "my_turn": my_turn,
        "state": r.5, "version": r.6, "winner_id": r.7, "is_draw": r.8,
        "i_won": r.7 == Some(me),
        "created_at": r.9, "updated_at": r.10, "finished_at": r.11,
    })
}

/// Tell the partner's open app that a game changed: an invite to accept, a
/// turn to play or a result to show. The room forwards to every listener
/// but the sender, so the mover does not get an echo; notify_partner above
/// stays the wake-up when the app is closed.
pub(crate) fn room_game(state: &AppState, couple_id: Uuid, from: Uuid, id: Uuid, event: &str) {
    let _ = state.room(couple_id).send(WsEnvelope {
        from,
        msg: json!({
            "type": "game",
            "payload": { "event": event, "game_id": id },
        }),
    });
}

fn check_json_size(v: &Value, max: usize, code: &'static str) -> ApiResult<()> {
    if v.to_string().len() > max {
        return Err(ApiError::bad_request(code));
    }
    Ok(())
}

pub(crate) async fn load_game(state: &AppState, couple_id: Uuid, id: Uuid) -> ApiResult<GameRow> {
    let row: Option<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {GAME_COLS} FROM games WHERE id = $1 AND couple_id = $2"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&state.pool)
    .await?;
    row.ok_or_else(ApiError::not_found)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GameCreateBody {
    pub kind: String,
    pub state: Option<Value>,
    /// Private setup data for Battleship and Guess Who; never stored in games.state.
    pub secret: Option<Value>,
    /// "me" (default) or "partner": who moves first after accept.
    pub first_turn: Option<String>,
}

pub async fn games_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<GameCreateBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    state.rate_limit(&format!("games:{}", auth.user_id), 30, 3600)?;
    if !GAME_KINDS.contains(&body.kind.as_str()) {
        return Err(ApiError::bad_request("invalid_kind"));
    }
    if crate::sealed_games::is_kind(&body.kind) {
        return crate::sealed_games::create(&state, &auth, &body).await;
    }
    if crate::maze::is_kind(&body.kind) {
        return crate::maze::create(&state, &auth, &body).await;
    }
    if body.secret.is_some() {
        return Err(ApiError::bad_request("invalid_secret"));
    }
    let game_state = body.state.clone().unwrap_or_else(|| json!({}));
    check_json_size(&game_state, MAX_STATE_BYTES, "state_too_large")?;
    // "none" (spec R-28): co-op games without strict alternation — both
    // partners may move concurrently (Pairfall simultaneous). current_turn
    // stays NULL and games_turn skips the turn check for NULL.
    let first_turn: Option<Uuid> = match body.first_turn.as_deref() {
        None | Some("me") => Some(auth.user_id),
        Some("partner") => Some(
            partner_id(&state, couple_id, auth.user_id)
                .await?
                .ok_or_else(|| ApiError::bad_request("no_partner"))?,
        ),
        Some("none") => None,
        Some(_) => return Err(ApiError::bad_request("invalid_first_turn")),
    };
    let id = Uuid::new_v4();
    let row: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "INSERT INTO games (id, couple_id, kind, created_by, current_turn, state)
         VALUES ($1,$2,$3,$4,$5,$6) RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(couple_id)
    .bind(&body.kind)
    .bind(auth.user_id)
    .bind(first_turn)
    .bind(&game_state)
    .fetch_one(&state.pool)
    .await?;
    state.notify_partner(couple_id, auth.user_id, "game_invite", id.to_string());
    room_game(&state, couple_id, auth.user_id, id, "invited");
    Ok((StatusCode::CREATED, Json(game_json(&row, auth.user_id))))
}

pub async fn games_list(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    if let Some(s) = q.status.as_deref() {
        if !matches!(
            s,
            "invited" | "active" | "finished" | "declined" | "cancelled"
        ) {
            return Err(ApiError::bad_request("invalid_status"));
        }
    }
    if let Some(k) = q.kind.as_deref() {
        if !GAME_KINDS.contains(&k) {
            return Err(ApiError::bad_request("invalid_kind"));
        }
    }
    let rows: Vec<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {GAME_COLS} FROM games WHERE couple_id = $1
           AND ($2::text IS NULL OR status = $2)
           AND ($3::text IS NULL OR kind = $3)
         ORDER BY updated_at DESC LIMIT $4"
    )))
    .bind(couple_id)
    .bind(&q.status)
    .bind(&q.kind)
    .bind(limit(&q, 50, 200))
    .fetch_all(&state.pool)
    .await?;
    let games: Vec<Value> = rows.iter().map(|r| game_json(r, auth.user_id)).collect();
    Ok(Json(json!({ "games": games })))
}

pub async fn games_get(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let row = load_game(&state, couple_id, id).await?;
    let turns: i64 = sqlx::query_scalar("SELECT count(*) FROM game_turns WHERE game_id = $1")
        .bind(id)
        .fetch_one(&state.pool)
        .await?;
    let mut out = game_json(&row, auth.user_id);
    if crate::sealed_games::is_kind(&row.1) {
        out = crate::sealed_games::private_view(&state, couple_id, id, auth.user_id, out).await?;
    }
    out["turn_count"] = json!(turns);
    Ok(Json(out))
}

pub async fn games_turns(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    load_game(&state, couple_id, id).await?; // isolation check
    let rows: Vec<(i32, Uuid, Value, DateTime<Utc>)> = sqlx::query_as(
        "SELECT seq, player_id, move, created_at FROM game_turns
         WHERE game_id = $1 AND couple_id = $2 AND seq > $3
         ORDER BY seq ASC LIMIT $4",
    )
    .bind(id)
    .bind(couple_id)
    .bind(q.after_seq.unwrap_or(0))
    .bind(limit(&q, 100, 500))
    .fetch_all(&state.pool)
    .await?;
    let turns: Vec<Value> = rows
        .iter()
        .map(|r| {
            json!({
                "seq": r.0, "player_id": r.1, "mine": r.1 == auth.user_id,
                "move": r.2, "created_at": r.3,
            })
        })
        .collect();
    Ok(Json(json!({ "turns": turns })))
}

/// Running score per kind: finished games only, from my point of view.
pub async fn games_summary(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let rows: Vec<(String, i64, i64, i64, i64, i64)> = sqlx::query_as(
        "SELECT kind,
                count(*) FILTER (WHERE status = 'finished'),
                count(*) FILTER (WHERE status = 'finished' AND winner_id = $2),
                count(*) FILTER (WHERE status = 'finished' AND winner_id IS NOT NULL AND winner_id <> $2),
                count(*) FILTER (WHERE status = 'finished' AND is_draw),
                count(*) FILTER (WHERE status IN ('invited', 'active'))
         FROM games WHERE couple_id = $1 GROUP BY kind ORDER BY kind",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .fetch_all(&state.pool)
    .await?;
    let by_kind: Vec<Value> = rows
        .iter()
        .map(|r| {
            json!({
                "kind": r.0, "played": r.1, "my_wins": r.2,
                "partner_wins": r.3, "draws": r.4, "open": r.5,
            })
        })
        .collect();
    Ok(Json(json!({ "by_kind": by_kind })))
}

/// Shared transition helper for accept/decline/cancel/resign/finish:
/// locks the row, checks actor + status, applies the update.
async fn game_transition<F>(
    state: &AppState,
    couple_id: Uuid,
    id: Uuid,
    check: F,
    update_sql: &str,
    binds: Vec<Uuid>,
) -> ApiResult<GameRow>
where
    F: FnOnce(&GameRow) -> ApiResult<()>,
{
    let mut tx = state.pool.begin().await?;
    let row: Option<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {GAME_COLS} FROM games WHERE id = $1 AND couple_id = $2 FOR UPDATE"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&mut *tx)
    .await?;
    let row = row.ok_or_else(ApiError::not_found)?;
    check(&row)?;
    let mut query = sqlx::query_as::<_, GameRow>(AssertSqlSafe(format!(
        "UPDATE games SET {update_sql}, version = version + 1, updated_at = now()
         WHERE id = $1 RETURNING {GAME_COLS}"
    )))
    .bind(id);
    for b in binds {
        query = query.bind(b);
    }
    let updated = query.fetch_one(&mut *tx).await?;
    if matches!(updated.2.as_str(), "declined" | "cancelled") {
        sqlx::query("DELETE FROM game_secrets WHERE game_id=$1 AND couple_id=$2")
            .bind(id)
            .bind(couple_id)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;
    Ok(updated)
}

pub(crate) fn invalid_state() -> ApiError {
    ApiError::conflict("invalid_state")
}

pub async fn games_accept(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let me = auth.user_id;
    let row = game_transition(
        &state,
        couple_id,
        id,
        |r| {
            if r.2 != "invited" || r.3 == me {
                Err(invalid_state())
            } else if r.9 < chrono::Utc::now() - chrono::Duration::days(7) {
                // Invite expiry semantics: a week-old invite must not join
                // a house later; the inviter sends a fresh one instead.
                Err(ApiError::conflict("invite_expired"))
            } else {
                Ok(())
            }
        },
        "status = 'active'",
        vec![],
    )
    .await?;
    state.notify_partner(couple_id, auth.user_id, "game_accepted", id.to_string());
    room_game(&state, couple_id, auth.user_id, id, "accepted");
    Ok(Json(game_json(&row, auth.user_id)))
}

pub async fn games_decline(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let me = auth.user_id;
    let row = game_transition(
        &state,
        couple_id,
        id,
        |r| {
            if r.2 != "invited" || r.3 == me {
                Err(invalid_state())
            } else {
                Ok(())
            }
        },
        "status = 'declined', current_turn = NULL, finished_at = now()",
        vec![],
    )
    .await?;
    room_game(&state, couple_id, auth.user_id, id, "declined");
    Ok(Json(game_json(&row, auth.user_id)))
}

pub async fn games_cancel(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let me = auth.user_id;
    let row = game_transition(
        &state,
        couple_id,
        id,
        |r| {
            if r.2 != "invited" || r.3 != me {
                Err(invalid_state())
            } else {
                Ok(())
            }
        },
        "status = 'cancelled', current_turn = NULL, finished_at = now()",
        vec![],
    )
    .await?;
    room_game(&state, couple_id, auth.user_id, id, "cancelled");
    Ok(Json(game_json(&row, auth.user_id)))
}

pub async fn games_resign(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let kind = load_game(&state, couple_id, id).await?.1;
    if crate::sealed_games::is_kind(&kind) {
        return crate::sealed_games::resign(State(state), auth, Path(id.to_string())).await;
    }
    if crate::maze::is_kind(&kind) {
        return crate::maze::resign(State(state), auth, Path(id.to_string())).await;
    }
    let partner = partner_id(&state, couple_id, auth.user_id)
        .await?
        .ok_or_else(|| ApiError::bad_request("no_partner"))?;
    let row = game_transition(
        &state,
        couple_id,
        id,
        |r| {
            if r.2 != "active" {
                Err(invalid_state())
            } else {
                Ok(())
            }
        },
        "status = 'finished', winner_id = $2, current_turn = NULL, finished_at = now()",
        vec![partner],
    )
    .await?;
    state.notify_partner(couple_id, auth.user_id, "game_finished", id.to_string());
    room_game(&state, couple_id, auth.user_id, id, "finished");
    // Resignation pays the participation reward only when the game already
    // met the thresholds, and never the winner bonus.
    let users = crate::economy::members(&state, couple_id).await?;
    let duration_secs: i64 = sqlx::query_scalar(
        "SELECT EXTRACT(EPOCH FROM (now() - created_at))::bigint FROM games WHERE id=$1",
    )
    .bind(id)
    .fetch_one(&state.pool)
    .await?;
    let turns: i64 = sqlx::query_scalar("SELECT count(*) FROM game_turns WHERE game_id=$1")
        .bind(id)
        .fetch_one(&state.pool)
        .await?;
    crate::economy::award_game(
        &state,
        couple_id,
        id,
        &row.1,
        None,
        false,
        turns,
        duration_secs,
        &users,
        auth.today(&state.config),
    )
    .await?;
    Ok(Json(game_json(&row, auth.user_id)))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GameFinishBody {
    /// "me" | "partner" | "draw"
    pub winner: String,
    pub state: Option<Value>,
}

pub async fn games_finish(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<GameFinishBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let kind = load_game(&state, couple_id, id).await?.1;
    if crate::sealed_games::is_kind(&kind) || crate::maze::is_kind(&kind) {
        return Err(ApiError::conflict("server_managed_game"));
    }
    if let Some(s) = &body.state {
        check_json_size(s, MAX_STATE_BYTES, "state_too_large")?;
    }
    let (winner_id, is_draw) = match body.winner.as_str() {
        "me" => (Some(auth.user_id), false),
        "partner" => (
            Some(
                partner_id(&state, couple_id, auth.user_id)
                    .await?
                    .ok_or_else(|| ApiError::bad_request("no_partner"))?,
            ),
            false,
        ),
        "draw" => (None, true),
        _ => return Err(ApiError::bad_request("invalid_winner")),
    };
    let mut tx = state.pool.begin().await?;
    let row: Option<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {GAME_COLS} FROM games WHERE id = $1 AND couple_id = $2 FOR UPDATE"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&mut *tx)
    .await?;
    let row = row.ok_or_else(ApiError::not_found)?;
    if row.2 != "active" {
        return Err(invalid_state());
    }
    let updated: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE games SET status='finished', winner_id=$2, is_draw=$3,
                state=coalesce($4, state), current_turn=NULL,
                finished_at=now(), version=version+1, updated_at=now()
         WHERE id=$1 RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(winner_id)
    .bind(is_draw)
    .bind(&body.state)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    state.notify_partner(couple_id, auth.user_id, "game_finished", id.to_string());
    room_game(&state, couple_id, auth.user_id, id, "finished");
    // Arcade participation reward (Phase 4 of the economy): both partners
    // are paid only when the session lasted and genuinely progressed, and
    // the winner bonus only on a natural finish. Abandoned games pay 0.
    let users = crate::economy::members(&state, couple_id).await?;
    let duration_secs: i64 = sqlx::query_scalar(
        "SELECT EXTRACT(EPOCH FROM (now() - created_at))::bigint FROM games WHERE id=$1",
    )
    .bind(id)
    .fetch_one(&state.pool)
    .await?;
    let turns: i64 = sqlx::query_scalar("SELECT count(*) FROM game_turns WHERE game_id=$1")
        .bind(id)
        .fetch_one(&state.pool)
        .await?;
    crate::economy::award_game(
        &state,
        couple_id,
        id,
        &updated.1,
        if updated.8 { None } else { updated.7 },
        true,
        turns,
        duration_secs,
        &users,
        auth.today(&state.config),
    )
    .await?;
    Ok(Json(game_json(&updated, auth.user_id)))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GameStateBody {
    pub state: Value,
    /// Version the writer saw; mismatch means someone already wrote.
    pub expected_version: i32,
}

/// Saves a board's in-progress state without touching whose turn it is.
/// Co-op boards use it for things that are not moves: Charades' round
/// clock and deck, Word Connect's bonus words, Shikaku's lift and undo.
/// Turn order stays with /turn; sealed and server-managed games keep
/// their own endpoints.
pub async fn games_state(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(raw_id): Path<String>,
    Json(body): Json<GameStateBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&raw_id)?;
    let row = load_game(&state, couple_id, id).await?;
    if crate::sealed_games::is_kind(&row.1) || crate::maze::is_kind(&row.1) {
        return Err(ApiError::conflict("server_managed_game"));
    }
    if row.2 != "active" {
        return Err(invalid_state());
    }
    if body.expected_version != row.6 {
        return Err(ApiError::conflict("version_conflict"));
    }
    check_json_size(&body.state, MAX_STATE_BYTES, "state_too_large")?;
    let updated: Option<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE games SET state=$2, version=version+1, updated_at=now()
         WHERE id=$1 AND version=$3 RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(&body.state)
    .bind(body.expected_version)
    .fetch_optional(&state.pool)
    .await?;
    let Some(updated) = updated else {
        return Err(ApiError::conflict("version_conflict"));
    };
    room_game(&state, couple_id, auth.user_id, id, "state");
    Ok(Json(game_json(&updated, auth.user_id)))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GameTurnBody {
    #[serde(rename = "move")]
    pub mv: Value,
    pub state: Value,
    /// Version the mover saw; mismatch means someone already moved.
    pub expected_version: i32,
    /// "partner" (default) | "me" (move again) | "none" (either may
    /// move next; for co-op games without strict alternation).
    pub next_turn: Option<String>,
}

/// Play a turn: only the player whose turn it is (or either, when
/// current_turn is null), only while active, optimistic version check.
pub async fn games_turn(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<GameTurnBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let kind = load_game(&state, couple_id, id).await?.1;
    if crate::sealed_games::is_kind(&kind) {
        return crate::sealed_games::turn(State(state), auth, Path(id.to_string()), Json(body))
            .await;
    }
    if crate::maze::is_kind(&kind) {
        return Err(ApiError::conflict("server_managed_game"));
    }
    check_json_size(&body.mv, MAX_MOVE_BYTES, "move_too_large")?;
    check_json_size(&body.state, MAX_STATE_BYTES, "state_too_large")?;
    let partner = partner_id(&state, couple_id, auth.user_id).await?;
    let next_turn: Option<Uuid> = match body.next_turn.as_deref() {
        None | Some("partner") => Some(partner.ok_or_else(|| ApiError::bad_request("no_partner"))?),
        Some("me") => Some(auth.user_id),
        Some("none") => None,
        Some(_) => return Err(ApiError::bad_request("invalid_next_turn")),
    };

    let mut tx = state.pool.begin().await?;
    let row: Option<GameRow> = sqlx::query_as(AssertSqlSafe(format!(
        "SELECT {GAME_COLS} FROM games WHERE id = $1 AND couple_id = $2 FOR UPDATE"
    )))
    .bind(id)
    .bind(couple_id)
    .fetch_optional(&mut *tx)
    .await?;
    let row = row.ok_or_else(ApiError::not_found)?;
    if row.2 != "active" {
        return Err(invalid_state());
    }
    if row.6 != body.expected_version {
        return Err(ApiError::conflict("version_conflict"));
    }
    if let Some(turn) = row.4 {
        if turn != auth.user_id {
            return Err(ApiError::conflict("not_your_turn"));
        }
    }
    let seq: i32 =
        sqlx::query_scalar("SELECT coalesce(max(seq), 0) + 1 FROM game_turns WHERE game_id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    sqlx::query(
        "INSERT INTO game_turns (id, game_id, couple_id, player_id, seq, move)
         VALUES ($1,$2,$3,$4,$5,$6)",
    )
    .bind(Uuid::new_v4())
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(seq)
    .bind(&body.mv)
    .execute(&mut *tx)
    .await?;
    let updated: GameRow = sqlx::query_as(AssertSqlSafe(format!(
        "UPDATE games SET state=$2, current_turn=$3, version=version+1, updated_at=now()
         WHERE id=$1 RETURNING {GAME_COLS}"
    )))
    .bind(id)
    .bind(&body.state)
    .bind(next_turn)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    if next_turn != Some(auth.user_id) {
        state.notify_partner(couple_id, auth.user_id, "game_turn", id.to_string());
        room_game(&state, couple_id, auth.user_id, id, "turn");
    }
    let mut out = game_json(&updated, auth.user_id);
    out["seq"] = json!(seq);
    Ok(Json(out))
}

// ---------- location ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LocationBody {
    pub lat: f64,
    pub lng: f64,
}

/// Latest point only (audit M4): one row per partner, overwritten.
pub async fn location_put(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<LocationBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    if !body.lat.is_finite()
        || !body.lng.is_finite()
        || !(-90.0..=90.0).contains(&body.lat)
        || !(-180.0..=180.0).contains(&body.lng)
    {
        return Err(ApiError::bad_request("invalid_location"));
    }
    state.rate_limit(&format!("location:{}", auth.user_id), 240, 3600)?;
    sqlx::query(
        "INSERT INTO locations (couple_id, user_id, lat, lng, updated_at)
         VALUES ($1,$2,$3,$4,now())
         ON CONFLICT (couple_id, user_id)
         DO UPDATE SET lat=EXCLUDED.lat, lng=EXCLUDED.lng, updated_at=now()",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(body.lat)
    .bind(body.lng)
    .execute(&state.pool)
    .await?;
    Ok(Json(json!({ "ok": true })))
}

/// Sharing switched off: the stored point is deleted, not just hidden.
pub async fn location_clear(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    sqlx::query("DELETE FROM locations WHERE couple_id=$1 AND user_id=$2")
        .bind(couple_id)
        .bind(auth.user_id)
        .execute(&state.pool)
        .await?;
    Ok(Json(json!({ "ok": true })))
}

/// The partner's latest point, if they share one.
pub async fn location_get(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let row: Option<(f64, f64, DateTime<Utc>)> = sqlx::query_as(
        "SELECT lat, lng, updated_at FROM locations
         WHERE couple_id=$1 AND user_id <> $2",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .fetch_optional(&state.pool)
    .await?;
    let partner = row.map(|(lat, lng, at)| json!({ "lat": lat, "lng": lng, "updated_at": at }));
    Ok(Json(json!({ "partner": partner })))
}

// ---------- drawings ----------

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DrawingBody {
    pub media_id: Uuid,
    pub caption: Option<String>,
}

// A drawing joined with its media row, flat: drawing id, author id, caption,
// created_at, then the MediaRow columns (12 columns in total; sqlx maps
// flat tuples only).
type DrawingRow = (
    Uuid,
    Uuid,
    Option<String>,
    DateTime<Utc>,
    Uuid,
    Uuid,
    String,
    String,
    i64,
    String,
    DateTime<Utc>,
    Option<DateTime<Utc>>,
);

const DRAWING_SELECT: &str = "SELECT d.id, d.author_id, d.caption, d.created_at,
            m.id, m.uploader_id, m.object_key, m.content_type, m.content_length,
            m.status, m.created_at, m.ready_at
     FROM drawings d JOIN media_objects m ON m.id = d.media_id";

fn drawing_json(state: &AppState, r: &DrawingRow, me: Uuid) -> Value {
    let media: MediaRow = (
        r.4,
        r.5,
        r.6.clone(),
        r.7.clone(),
        r.8,
        r.9.clone(),
        r.10,
        r.11,
    );
    json!({
        "id": r.0, "author_id": r.1, "mine": r.1 == me,
        "caption": r.2, "created_at": r.3,
        "media": media_json(state, &media, me),
    })
}

/// Save a drawing: the uploaded PNG's media id plus an optional caption.
pub async fn drawings_create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<DrawingBody>,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let caption = opt_text(&body.caption, 200, "invalid_drawing")?;
    let media = load_media(&state, couple_id, body.media_id).await?;
    if media.5 != "ready" || media.1 != auth.user_id {
        return Err(ApiError::bad_request("invalid_media"));
    }
    let id = Uuid::new_v4();
    let created: DateTime<Utc> = sqlx::query_scalar(
        "INSERT INTO drawings (id, couple_id, author_id, media_id, caption)
         VALUES ($1,$2,$3,$4,$5) RETURNING created_at",
    )
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(body.media_id)
    .bind(&caption)
    .fetch_one(&state.pool)
    .await?;
    state.notify_partner(couple_id, auth.user_id, "drawing", id.to_string());
    crate::economy::on_drawing(
        &state,
        couple_id,
        auth.user_id,
        id,
        auth.today(&state.config),
    )
    .await?;
    let row: DrawingRow = (
        id,
        auth.user_id,
        caption,
        created,
        media.0,
        media.1,
        media.2,
        media.3,
        media.4,
        media.5,
        media.6,
        media.7,
    );
    Ok((
        StatusCode::CREATED,
        Json(drawing_json(&state, &row, auth.user_id)),
    ))
}

/// Newest first, both partners' drawings.
pub async fn drawings_list(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let rows: Vec<DrawingRow> = sqlx::query_as(AssertSqlSafe(format!(
        "{DRAWING_SELECT} WHERE d.couple_id = $1
         ORDER BY d.created_at DESC LIMIT $2"
    )))
    .bind(couple_id)
    .bind(limit(&q, 30, 100))
    .fetch_all(&state.pool)
    .await?;
    let drawings: Vec<Value> = rows
        .iter()
        .map(|r| drawing_json(&state, r, auth.user_id))
        .collect();
    Ok(Json(json!({ "drawings": drawings })))
}

/// Only the author deletes their drawing; its media row and R2 object go too.
pub async fn drawings_delete(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let id = parse_id(&id)?;
    let deleted: Option<(Uuid,)> = sqlx::query_as(
        "DELETE FROM drawings WHERE id=$1 AND couple_id=$2 AND author_id=$3
         RETURNING media_id",
    )
    .bind(id)
    .bind(couple_id)
    .bind(auth.user_id)
    .fetch_optional(&state.pool)
    .await?;
    let Some((media_id,)) = deleted else {
        return Err(ApiError::not_found());
    };
    let media = load_media(&state, couple_id, media_id).await;
    sqlx::query("DELETE FROM media_objects WHERE id=$1 AND couple_id=$2")
        .bind(media_id)
        .bind(couple_id)
        .execute(&state.pool)
        .await?;
    if let (Ok(row), Some(cfg)) = (media, state.media.clone()) {
        object_delete(cfg, row.2).await;
    }
    Ok(Json(json!({ "ok": true })))
}

// ---------- date ideas ----------

/// The house's votes as {idea: {me, partner}}. An idea appears once
/// either partner has voted on it; an idea nobody voted on is absent.
async fn ideas_state_json(state: &AppState, couple_id: Uuid, me: Uuid) -> ApiResult<Value> {
    // Exactly two members, so any row that is not mine is the partner's
    // (same rule location_get uses for the partner's point).
    let rows: Vec<(String, bool, bool)> = sqlx::query_as(
        "SELECT idea_id,
                bool_or(user_id = $2 AND liked),
                bool_or(user_id <> $2 AND liked)
         FROM date_idea_votes WHERE couple_id = $1 GROUP BY idea_id",
    )
    .bind(couple_id)
    .bind(me)
    .fetch_all(&state.pool)
    .await?;
    let mut votes = std::collections::HashMap::new();
    for (idea, mine, theirs) in rows {
        votes.insert(idea, json!({ "me": mine, "partner": theirs }));
    }
    Ok(json!({ "votes": votes }))
}

pub async fn ideas_state(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    Ok(Json(
        ideas_state_json(&state, couple_id, auth.user_id).await?,
    ))
}

// ---------- unlink ----------

/// Deletes the house and everything shared in it (unlink). Uploaded media
/// goes from R2 best-effort first; every row goes in one transaction.
pub async fn wipe_house(state: &AppState, couple_id: Uuid) -> ApiResult<()> {
    crate::maze::stop_couple(state, couple_id);
    let keys: Vec<String> =
        sqlx::query_scalar("SELECT object_key FROM media_objects WHERE couple_id=$1")
            .bind(couple_id)
            .fetch_all(&state.pool)
            .await?;
    if let Some(cfg) = state.media.clone() {
        for key in keys {
            object_delete(cfg.clone(), key).await;
        }
    }
    let mut tx = state.pool.begin().await?;
    for sql in [
        "DELETE FROM promises WHERE couple_id=$1",
        "DELETE FROM custom_rewards WHERE couple_id=$1",
        "DELETE FROM house_items WHERE couple_id=$1",
        "DELETE FROM user_items WHERE couple_id=$1",
        "DELETE FROM economy_requests WHERE couple_id=$1",
        "DELETE FROM coin_ledger WHERE couple_id=$1",
        "DELETE FROM affection_xp WHERE couple_id=$1",
        "DELETE FROM memories WHERE couple_id=$1",
        "DELETE FROM drawings WHERE couple_id=$1",
        "DELETE FROM media_objects WHERE couple_id=$1",
        "DELETE FROM locations WHERE couple_id=$1",
        "DELETE FROM date_idea_votes WHERE couple_id=$1",
        "DELETE FROM date_ideas WHERE couple_id=$1",
        "DELETE FROM charades_words WHERE couple_id=$1",
        "DELETE FROM advent_doors WHERE couple_id=$1",
        "DELETE FROM love_notes WHERE couple_id=$1",
        "DELETE FROM plans WHERE couple_id=$1",
        "DELETE FROM bucket_items WHERE couple_id=$1",
        "DELETE FROM game_turns WHERE couple_id=$1",
        "DELETE FROM games WHERE couple_id=$1",
        "DELETE FROM canvas_events WHERE couple_id=$1",
        "DELETE FROM spark_answers WHERE couple_id=$1",
        "DELETE FROM quiz_answers WHERE couple_id=$1",
        "DELETE FROM pairing_codes WHERE couple_id=$1",
        "DELETE FROM couple_members WHERE couple_id=$1",
        "DELETE FROM couples WHERE id=$1",
    ] {
        sqlx::query(sql).bind(couple_id).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    Ok(())
}
