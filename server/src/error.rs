use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::json;

/// One error shape for the whole API: {"error": "machine_code"}.
/// Messages never echo user content, tokens, or codes (audit L6).
#[derive(Debug)]
pub struct ApiError(pub StatusCode, pub &'static str);

pub type ApiResult<T> = Result<T, ApiError>;

impl ApiError {
    pub fn bad_request(code: &'static str) -> Self {
        Self(StatusCode::BAD_REQUEST, code)
    }
    pub fn unauthorized() -> Self {
        Self(StatusCode::UNAUTHORIZED, "unauthorized")
    }
    pub fn forbidden(code: &'static str) -> Self {
        Self(StatusCode::FORBIDDEN, code)
    }
    pub fn not_found() -> Self {
        Self(StatusCode::NOT_FOUND, "not_found")
    }
    pub fn conflict(code: &'static str) -> Self {
        Self(StatusCode::CONFLICT, code)
    }
    pub fn too_many() -> Self {
        Self(StatusCode::TOO_MANY_REQUESTS, "rate_limited")
    }
    pub fn internal() -> Self {
        Self(StatusCode::INTERNAL_SERVER_ERROR, "internal")
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.0, Json(json!({ "error": self.1 }))).into_response()
    }
}

impl From<sqlx::Error> for ApiError {
    fn from(e: sqlx::Error) -> Self {
        // Log the class of failure only; query text can carry user content.
        eprintln!(
            "db error: {}",
            e.to_string().chars().take(120).collect::<String>()
        );
        Self::internal()
    }
}
