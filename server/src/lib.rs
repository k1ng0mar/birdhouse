#![allow(clippy::type_complexity)] // sqlx row tuples

pub mod advent;
pub mod ai;
pub mod content;
pub mod economy;
pub mod error;
pub mod handlers;
pub mod house;
pub mod ideas;
pub mod live;
pub mod maze;
pub mod media;
pub mod push;
pub mod sealed_games;
pub mod security;
pub mod streak;
pub mod ws;

use axum::extract::{DefaultBodyLimit, FromRequestParts};
use axum::http::request::Parts;
use axum::routing::{delete, get, post, put};
use axum::Router;
use chrono::{DateTime, NaiveDate, Utc};
use error::{ApiError, ApiResult};
use security::RateLimiter;
use serde::Serialize;
use sqlx::PgPool;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use tokio::sync::broadcast;
use uuid::Uuid;

#[derive(Clone)]
pub struct Config {
    pub database_url: String,
    pub bind_addr: String,
    pub trust_proxy: bool,
    /// Fallback only: used for a partner who has not set an IANA
    /// timezone yet. See streak::couple_day.
    pub streak_utc_offset_minutes: i64,
    pub access_ttl_minutes: i64,
    pub refresh_ttl_days: i64,
}

impl Config {
    pub fn from_env() -> Result<Self, String> {
        let database_url =
            std::env::var("DATABASE_URL").map_err(|_| "DATABASE_URL is required".to_string())?;
        Ok(Self {
            database_url,
            bind_addr: std::env::var("BIND_ADDR").unwrap_or_else(|_| "127.0.0.1:8080".into()),
            trust_proxy: std::env::var("TRUST_PROXY").is_ok_and(|v| v == "1"),
            streak_utc_offset_minutes: env_i64("STREAK_UTC_OFFSET_MINUTES", 60),
            access_ttl_minutes: env_i64("ACCESS_TTL_MINUTES", 15),
            refresh_ttl_days: env_i64("REFRESH_TTL_DAYS", 30),
        })
    }
}

fn env_i64(key: &str, default: i64) -> i64 {
    std::env::var(key)
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(default)
}

/// A message fanned out to a couple's room. `from` lets the server skip
/// echoing a sender's own strokes back to them.
#[derive(Clone)]
pub struct WsEnvelope {
    pub from: Uuid,
    pub msg: serde_json::Value,
}

#[derive(Clone)]
pub struct AppState {
    pub pool: PgPool,
    pub config: Arc<Config>,
    pub limiter: Arc<Mutex<RateLimiter>>,
    pub rooms: Arc<Mutex<HashMap<Uuid, broadcast::Sender<WsEnvelope>>>>,
    pub presence: Arc<Mutex<HashMap<(Uuid, Uuid), usize>>>, // (couple, user) -> conns
    /// None = FCM not configured; sends are no-ops (audit M2).
    pub push: Option<Arc<push::PushSender>>,
    /// None = R2 media not configured; media endpoints answer 503.
    pub media: Option<Arc<media::MediaConfig>>,
    /// Live Maze Chase matches by game id. Each runs its own 20 Hz task and
    /// is dropped when the match ends or both phones go away.
    pub maze: Arc<Mutex<HashMap<Uuid, Arc<Mutex<maze::Live>>>>>,
    /// None = no AI endpoint configured; AI features answer 503.
    pub ai: Option<Arc<ai::AiConfig>>,
}

impl AppState {
    pub fn new(pool: PgPool, config: Config) -> Self {
        let push = push::PushSender::from_env().map(Arc::new);
        let media = media::MediaConfig::from_env().map(Arc::new);
        match &media {
            Some(m) => println!("r2 media enabled (bucket {})", m.bucket),
            None => println!("r2 media disabled (R2_MEDIA_* unset)"),
        }
        Self {
            pool,
            config: Arc::new(config),
            limiter: Arc::new(Mutex::new(RateLimiter::new())),
            rooms: Arc::new(Mutex::new(HashMap::new())),
            presence: Arc::new(Mutex::new(HashMap::new())),
            push,
            media,
            maze: Arc::new(Mutex::new(HashMap::new())),
            ai: ai::AiConfig::from_env().map(Arc::new),
        }
    }

    pub fn rate_limit(&self, key: &str, max: usize, window_secs: u64) -> ApiResult<()> {
        let ok = self.limiter.lock().unwrap().allow(
            key,
            max,
            std::time::Duration::from_secs(window_secs),
        );
        if ok {
            Ok(())
        } else {
            Err(ApiError::too_many())
        }
    }

    pub fn room(&self, couple_id: Uuid) -> broadcast::Sender<WsEnvelope> {
        self.rooms
            .lock()
            .unwrap()
            .entry(couple_id)
            .or_insert_with(|| broadcast::channel(256).0)
            .clone()
    }

    /// Fire-and-forget FCM wake-up to the partner (audit M2: type +
    /// opaque id only). Never blocks or fails the request that caused
    /// it; a dead registration token is deleted so it is not retried.
    pub fn notify_partner(
        &self,
        couple_id: Uuid,
        actor_id: Uuid,
        kind: &'static str,
        opaque_id: String,
    ) {
        let Some(sender) = self.push.clone() else {
            return;
        };
        let pool = self.pool.clone();
        tokio::spawn(async move {
            let row: Option<(Uuid, String)> = sqlx::query_as(
                "SELECT pt.user_id, pt.token FROM push_tokens pt
                 JOIN couple_members m ON m.user_id = pt.user_id
                 WHERE m.couple_id = $1 AND pt.user_id <> $2",
            )
            .bind(couple_id)
            .bind(actor_id)
            .fetch_optional(&pool)
            .await
            .ok()
            .flatten();
            let Some((partner_id, token)) = row else {
                return;
            };
            let outcome =
                tokio::task::spawn_blocking(move || sender.send(&token, kind, &opaque_id))
                    .await
                    .unwrap_or(push::SendOutcome::Failed);
            if matches!(outcome, push::SendOutcome::TokenDead) {
                let _ = sqlx::query("DELETE FROM push_tokens WHERE user_id = $1")
                    .bind(partner_id)
                    .execute(&pool)
                    .await;
            }
        });
    }
}

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/health", get(handlers::health))
        .route("/v1/auth/register", post(handlers::register))
        .route("/v1/auth/login", post(handlers::login))
        .route("/v1/auth/refresh", post(handlers::refresh))
        .route("/v1/auth/recover", post(handlers::recover))
        .route("/v1/auth/logout", post(handlers::logout))
        .route("/v1/auth/logout-all", post(handlers::logout_all))
        .route(
            "/v1/auth/recovery/regenerate",
            post(handlers::regenerate_recovery),
        )
        .route("/v1/auth/password", post(handlers::change_password))
        .route("/v1/me", get(handlers::me).delete(handlers::delete_me))
        .route("/v1/me/timezone", put(handlers::set_timezone))
        .route("/v1/me/anniversary", put(handlers::set_anniversary))
        .route("/v1/me/first-run", put(handlers::first_run))
        .route("/v1/me/character", put(handlers::set_character))
        .route("/v1/pairing/create", post(handlers::pairing_create))
        .route("/v1/pairing/join", post(handlers::pairing_join))
        .route("/v1/pairing/regenerate", post(handlers::pairing_regenerate))
        .route("/v1/pairing/unlink", post(handlers::pairing_unlink))
        .route(
            "/v1/spark/today",
            get(handlers::spark_today).post(handlers::spark_answer),
        )
        .route("/v1/quizzes", get(handlers::quiz_list))
        .route("/v1/quizzes/more", post(content::quiz_more))
        .route(
            "/v1/quizzes/{id}",
            get(handlers::quiz_get).post(handlers::quiz_answer),
        )
        .route("/v1/charades/words", get(content::charades_words))
        .route("/v1/charades/more", post(content::charades_more))
        .route("/v1/streak", get(handlers::streak_get))
        .route("/v1/streak/repair", post(handlers::streak_repair))
        .route(
            "/v1/push/register",
            post(handlers::push_register).delete(handlers::push_unregister),
        )
        // House features. Every handler derives couple_id from the
        // session (AuthUser), never from the payload (audit H4).
        .route(
            "/v1/notes",
            get(house::notes_list).post(house::notes_create),
        )
        .route("/v1/notes/{id}", delete(house::notes_delete))
        .route("/v1/notes/{id}/read", post(house::notes_read))
        .route(
            "/v1/plans",
            get(house::plans_list).post(house::plans_create),
        )
        .route(
            "/v1/plans/{id}",
            get(house::plans_get)
                .put(house::plans_replace)
                .delete(house::plans_delete),
        )
        .route(
            "/v1/bucket",
            get(house::bucket_list).post(house::bucket_create),
        )
        .route(
            "/v1/bucket/{id}",
            put(house::bucket_replace).delete(house::bucket_delete),
        )
        .route(
            "/v1/memories",
            get(house::memories_list).post(house::memories_create),
        )
        .route(
            "/v1/memories/{id}",
            get(house::memories_get)
                .put(house::memories_replace)
                .delete(house::memories_delete),
        )
        .route(
            "/v1/media/presign-upload",
            post(house::media_presign_upload),
        )
        .route("/v1/media/{id}/complete", post(house::media_complete))
        .route(
            "/v1/media/{id}",
            get(house::media_get).delete(house::media_delete),
        )
        .route("/v1/ideas/state", get(house::ideas_state))
        .route("/v1/advent", get(advent::get))
        .route("/v1/advent/{day}/open", post(advent::open))
        .route("/v1/advent/{day}/done", post(advent::done))
        .route("/v1/ideas", get(ideas::list))
        .route("/v1/ideas/vote", post(ideas::vote))
        .route("/v1/ideas/more", post(ideas::more))
        .route("/v1/ideas/weekly", post(ideas::weekly))
        .route(
            "/v1/location",
            get(house::location_get)
                .put(house::location_put)
                .delete(house::location_clear),
        )
        .route(
            "/v1/drawings",
            get(house::drawings_list).post(house::drawings_create),
        )
        .route("/v1/drawings/{id}", delete(house::drawings_delete))
        .route(
            "/v1/games",
            get(house::games_list).post(house::games_create),
        )
        .route("/v1/games/characters", get(sealed_games::characters))
        .route("/v1/games/summary", get(house::games_summary))
        .route("/v1/games/{id}", get(house::games_get))
        .route("/v1/games/{id}/turns", get(house::games_turns))
        .route("/v1/games/{id}/lock", post(sealed_games::lock_secret))
        .route("/v1/games/{id}/accept", post(house::games_accept))
        .route("/v1/games/{id}/decline", post(house::games_decline))
        .route("/v1/games/{id}/cancel", post(house::games_cancel))
        .route("/v1/games/{id}/state", post(house::games_state))
        .route("/v1/games/{id}/turn", post(house::games_turn))
        .route("/v1/games/{id}/resign", post(house::games_resign))
        .route("/v1/games/{id}/finish", post(house::games_finish))
        // Maze Chase (game 20): a live match, server-owned at 20 ticks a
        // second. `input` carries wanted directions and ability triggers
        // only; the snapshot comes back over the socket and from `session`.
        .route("/v1/games/{id}/maze", get(maze::session))
        .route("/v1/games/{id}/maze/join", post(maze::join))
        .route("/v1/games/{id}/maze/input", post(maze::input))
        .route("/v1/games/{id}/maze/beat", post(maze::beat))
        .route("/v1/ws", get(ws::ws_handler))
        // Coins economy. GETs never write; awards happen on the
        // qualifying writes and in economy::reconcile_loop.
        .route("/v1/economy", get(economy::economy_summary))
        .route("/v1/economy/ledger", get(economy::economy_ledger))
        .route("/v1/economy/jar", post(economy::economy_jar))
        .route("/v1/pip", put(economy::pip_equip))
        .route("/v1/pet/propose", post(economy::pet_propose))
        .route("/v1/pet/accept", post(economy::pet_accept))
        .route("/v1/shop", get(economy::shop_list))
        .route("/v1/shop/buy", post(economy::shop_buy))
        .route("/v1/shop/custom", post(economy::shop_custom_create))
        .route("/v1/shop/custom/{id}", delete(economy::shop_custom_delete))
        .route("/v1/shop/custom/{id}/buy", post(economy::shop_custom_buy))
        .route("/v1/promises", get(economy::promises_list))
        .route("/v1/promises/{id}", post(economy::promises_act))
        .layer(DefaultBodyLimit::max(64 * 1024))
        .layer(axum::middleware::from_fn_with_state(
            state.clone(),
            live::layer,
        ))
        .with_state(state)
}

/// Authenticated identity. couple_id comes from the session's membership
/// row only; request payloads have no couple field at all (audit H4).
pub struct AuthUser {
    pub user_id: Uuid,
    pub username: String,
    pub session_id: Uuid,
    pub family_id: Uuid,
    /// Active house, if paired and not disconnected.
    pub couple_id: Option<Uuid>,
    /// House the user belongs to even while disconnected (data retained).
    pub house_id: Option<Uuid>,
    /// My IANA timezone, if set.
    pub timezone: Option<String>,
    /// Partner's IANA timezone, if paired and set.
    pub partner_timezone: Option<String>,
}

impl AuthUser {
    pub fn require_couple(&self) -> ApiResult<Uuid> {
        self.couple_id
            .ok_or_else(|| ApiError::forbidden("not_paired"))
    }

    /// Couple day from both partners' timezones (streak::couple_day).
    pub fn today(&self, config: &Config) -> NaiveDate {
        streak::couple_day(
            self.timezone.as_deref(),
            self.partner_timezone.as_deref(),
            config.streak_utc_offset_minutes,
            Utc::now(),
        )
    }

    pub fn today_start_utc(&self, config: &Config) -> DateTime<Utc> {
        streak::couple_day_start_utc(
            self.timezone.as_deref(),
            self.partner_timezone.as_deref(),
            config.streak_utc_offset_minutes,
            self.today(config),
        )
    }
}

impl FromRequestParts<AppState> for AuthUser {
    type Rejection = ApiError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let token = parts
            .headers
            .get(axum::http::header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.strip_prefix("Bearer "))
            .ok_or_else(ApiError::unauthorized)?;
        let row: Option<(
            Uuid,
            Uuid,
            Uuid,
            String,
            Option<Uuid>,
            Option<bool>,
            Option<String>,
            Option<String>,
        )> = sqlx::query_as(
            "SELECT s.id, s.family_id, u.id, u.username, m.couple_id, m.active, u.timezone,
                    (SELECT u2.timezone FROM couple_members m2
                     JOIN users u2 ON u2.id = m2.user_id
                     WHERE m2.couple_id = m.couple_id AND m2.user_id <> u.id)
             FROM sessions s
             JOIN users u ON u.id = s.user_id
             LEFT JOIN couple_members m ON m.user_id = u.id
             WHERE s.access_hash = $1 AND s.revoked_at IS NULL
               AND s.access_expires_at > now()",
        )
        .bind(security::token_hash(token))
        .fetch_optional(&state.pool)
        .await
        .map_err(ApiError::from)?;
        let (
            session_id,
            family_id,
            user_id,
            username,
            house_id,
            active,
            timezone,
            partner_timezone,
        ) = row.ok_or_else(ApiError::unauthorized)?;
        let couple_id = if active == Some(true) { house_id } else { None };
        if let (Some(slot), Some(c)) = (parts.extensions.get::<live::AuthSlot>(), couple_id) {
            *slot.0.lock().unwrap() = Some((c, user_id));
        }
        Ok(AuthUser {
            user_id,
            username,
            session_id,
            family_id,
            couple_id,
            house_id,
            timezone,
            partner_timezone,
        })
    }
}

#[derive(Serialize)]
pub struct TokenPair {
    pub access_token: String,
    pub refresh_token: String,
    pub access_expires_at: DateTime<Utc>,
    pub refresh_expires_at: DateTime<Utc>,
}

/// Issue a fresh session in `family_id` (new family when None).
pub async fn issue_session(
    state: &AppState,
    user_id: Uuid,
    family_id: Option<Uuid>,
) -> ApiResult<TokenPair> {
    let access = security::new_token();
    let refresh = security::new_token();
    let now = Utc::now();
    let access_exp = now + chrono::Duration::minutes(state.config.access_ttl_minutes);
    let refresh_exp = now + chrono::Duration::days(state.config.refresh_ttl_days);
    sqlx::query(
        "INSERT INTO sessions (id, user_id, family_id, access_hash, access_expires_at,
                               refresh_hash, refresh_expires_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7)",
    )
    .bind(Uuid::new_v4())
    .bind(user_id)
    .bind(family_id.unwrap_or_else(Uuid::new_v4))
    .bind(security::token_hash(&access))
    .bind(access_exp)
    .bind(security::token_hash(&refresh))
    .bind(refresh_exp)
    .execute(&state.pool)
    .await?;
    Ok(TokenPair {
        access_token: access,
        refresh_token: refresh,
        access_expires_at: access_exp,
        refresh_expires_at: refresh_exp,
    })
}

/// Visitor IP from proxy headers, when TRUST_PROXY=1. CF-Connecting-IP
/// wins: Cloudflare overwrites it at the edge, so the client cannot pick
/// it, while the first X-Forwarded-For value is client-controlled (a
/// rotated header walked past every per-IP rate limit in the audit).
fn proxy_ip(headers: &axum::http::HeaderMap) -> Option<String> {
    if let Some(cf) = headers
        .get("cf-connecting-ip")
        .and_then(|v| v.to_str().ok())
    {
        let cf = cf.trim();
        if !cf.is_empty() {
            return Some(cf.to_string());
        }
    }
    let first = headers
        .get("x-forwarded-for")?
        .to_str()
        .ok()?
        .split(',')
        .next()?
        .trim();
    if first.is_empty() {
        None
    } else {
        Some(first.to_string())
    }
}

/// Client IP for rate limiting. X-Forwarded-For is honoured only when
/// TRUST_PROXY=1 (Caddy on the same box); otherwise it is spoofable.
pub fn client_ip(
    state: &AppState,
    headers: &axum::http::HeaderMap,
    addr: std::net::SocketAddr,
) -> String {
    if state.config.trust_proxy {
        if let Some(ip) = proxy_ip(headers) {
            return ip;
        }
    }
    addr.ip().to_string()
}

#[cfg(test)]
mod proxy_ip_tests {
    use super::proxy_ip;
    use axum::http::HeaderMap;

    fn headers(pairs: &[(&str, &str)]) -> HeaderMap {
        let mut h = HeaderMap::new();
        for (k, v) in pairs {
            h.insert(
                axum::http::HeaderName::from_bytes(k.as_bytes()).unwrap(),
                axum::http::HeaderValue::from_str(v).unwrap(),
            );
        }
        h
    }

    // The audit: 24 logins with a rotated X-Forwarded-For walked past the
    // per-IP limit because the first XFF value is client-controlled.
    #[test]
    fn cf_connecting_ip_beats_a_spoofed_xff() {
        let h = headers(&[
            ("cf-connecting-ip", "198.51.100.7"),
            ("x-forwarded-for", "6.6.6.1, 6.6.6.2"),
        ]);
        assert_eq!(proxy_ip(&h).as_deref(), Some("198.51.100.7"));
    }

    #[test]
    fn xff_first_value_when_no_cf_header() {
        let h = headers(&[("x-forwarded-for", "203.0.113.9, 10.0.0.1")]);
        assert_eq!(proxy_ip(&h).as_deref(), Some("203.0.113.9"));
    }

    #[test]
    fn empty_cf_header_falls_through_to_xff() {
        let h = headers(&[
            ("cf-connecting-ip", "  "),
            ("x-forwarded-for", "203.0.113.9"),
        ]);
        assert_eq!(proxy_ip(&h).as_deref(), Some("203.0.113.9"));
    }

    #[test]
    fn no_headers_means_no_proxy_ip() {
        assert_eq!(proxy_ip(&HeaderMap::new()), None);
        let h = headers(&[("x-forwarded-for", " , ")]);
        assert_eq!(proxy_ip(&h), None);
    }
}
