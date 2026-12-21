//! AI-written content for the house, stored on the server so an app
//! update is never needed: new quiz packs and charades prompts.
//!
//! The prompt carries the existing content only (quiz questions and
//! options, charades prompts and hints). Never names, notes or answers.
//!
//! POST /v1/quizzes/more    a new five-question pack
//! GET  /v1/charades/words  seed and house prompts, oldest first
//! POST /v1/charades/more   a batch of new prompts for this house
use crate::ai;
use crate::error::{ApiError, ApiResult};
use crate::{AppState, AuthUser};
use axum::extract::State;
use axum::http::StatusCode;
use axum::Json;
use serde_json::{json, Value};
use std::collections::HashSet;
use uuid::Uuid;

const QUIZ_SYSTEM: &str = "You write quiz packs for a couple in a long \
distance relationship. Each pack is a set of questions they answer about \
themselves, separately, then compare. Every question must be answerable \
by both of them without having lived the other's life. No question may be \
about the other person, their family or their private messages. Keep the \
tone warm, specific and everyday, with no therapy language, no \
buzzwords, no emoji, no exclamation marks and no two-word slogans.\nReturn JSON only: {\"title\":\"short pack name\",\"questions\":[{\"prompt\":\
\"...\",\"options\":[\"...\",\"...\",\"...\",\"...\"]}]}. Exactly 5 questions, \
exactly 4 options each. Options are first-person answers of at most 48 \
characters. Prompts are at most 90 characters. No right or wrong answers.\
Do not repeat the questions or options you are shown.";

const CHARADES_SYSTEM: &str = "You write prompts for a drawing-and-guessing \
game for a couple. Each prompt is a thing, an action or a scene that can \
be drawn without letters or numbers: one to four words, everyday and \
concrete. The hint is an indirect clue of at most 80 characters, never \
the prompt itself, with no emoji and no exclamation marks. Avoid prompts \
that need a specific language or culture. Return JSON only: {\"words\":\
[{\"prompt\":\"...\",\"hint\":\"...\"}]}. Exactly 12 prompts. Do not repeat or \
lightly reword any prompt you are shown.";

fn text(v: &Value, key: &str, max: usize) -> Option<String> {
    let s = v
        .get(key)?
        .as_str()?
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    let n = s.chars().count();
    (n > 0 && n <= max).then_some(s)
}

pub async fn quiz_more(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let Some(ai) = state.ai.clone() else {
        return Err(ApiError(StatusCode::SERVICE_UNAVAILABLE, "ai_disabled"));
    };
    state.rate_limit(&format!("quiz_more:{couple_id}"), 4, 86_400)?;
    let rows: Vec<(String, Value)> =
        sqlx::query_as("SELECT title, questions FROM content_packs WHERE active ORDER BY sort")
            .fetch_all(&state.pool)
            .await?;
    let mut seen = String::new();
    for (title, questions) in rows.iter().take(40) {
        seen.push_str(&format!("Pack: {title}\n"));
        if let Some(qs) = questions.as_array() {
            for q in qs {
                if let Some(p) = q.get("prompt").and_then(Value::as_str) {
                    seen.push_str(&format!("- {p}\n"));
                }
            }
        }
    }
    let user = format!("Write one new pack.\n\nExisting questions:\n{seen}");
    let reply = tokio::task::spawn_blocking(move || ai.complete(QUIZ_SYSTEM, &user))
        .await
        .map_err(|_| ApiError::internal())?
        .map_err(|e| {
            eprintln!("quiz more: {e}");
            ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable")
        })?;
    let Some(value) = ai::extract_json(&reply) else {
        return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
    };
    let title = text(&value, "title", 60).unwrap_or_default();
    let questions = value
        .get("questions")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    if title.chars().count() < 3 || questions.len() != 5 {
        return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
    }
    let mut clean = Vec::new();
    for q in &questions {
        let Some(prompt) = text(q, "prompt", 90) else {
            return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
        };
        let options = q
            .get("options")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        if options.len() != 4 {
            return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
        }
        let mut opts = Vec::new();
        for o in &options {
            let Some(opt) = o
                .as_str()
                .map(|s| s.split_whitespace().collect::<Vec<_>>().join(" "))
                .filter(|s| !s.is_empty() && s.chars().count() <= 48)
            else {
                return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
            };
            opts.push(Value::from(opt));
        }
        clean.push(json!({ "prompt": prompt, "options": opts }));
    }
    let id = format!("ai-quiz-{}", &Uuid::new_v4().simple().to_string()[..10]);
    let sort: i32 = sqlx::query_scalar("SELECT coalesce(max(sort), 0) + 10 FROM content_packs")
        .fetch_one(&state.pool)
        .await?;
    sqlx::query(
        "INSERT INTO content_packs (id, title, version, sort, questions) VALUES ($1,$2,1,$3,$4)",
    )
    .bind(&id)
    .bind(&title)
    .bind(sort)
    .bind(Value::Array(clean))
    .execute(&state.pool)
    .await?;
    Ok((
        StatusCode::CREATED,
        Json(json!({ "id": id, "title": title })),
    ))
}

pub async fn charades_words(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    let rows: Vec<(String, String, String)> = sqlx::query_as(
        "SELECT id, prompt, hint FROM charades_words
         WHERE active AND (couple_id IS NULL OR couple_id = $1)
         ORDER BY sort, created_at, id",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await?;
    Ok(Json(json!({
        "words": rows
            .iter()
            .map(|(id, prompt, hint)| json!({ "id": id, "prompt": prompt, "hint": hint }))
            .collect::<Vec<_>>(),
        "can_generate": state.ai.is_some(),
    })))
}

pub async fn charades_more(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let couple_id = auth.require_couple()?;
    let Some(ai) = state.ai.clone() else {
        return Err(ApiError(StatusCode::SERVICE_UNAVAILABLE, "ai_disabled"));
    };
    state.rate_limit(&format!("charades_more:{couple_id}"), 4, 86_400)?;
    let rows: Vec<(String, String)> = sqlx::query_as(
        "SELECT prompt, hint FROM charades_words
         WHERE active AND (couple_id IS NULL OR couple_id = $1)
         ORDER BY sort, created_at LIMIT 120",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await?;
    let mut seen = String::new();
    for (prompt, hint) in &rows {
        seen.push_str(&format!("- {prompt} ({hint})\n"));
    }
    let user = format!("Write 12 new prompts.\n\nPrompts already in use:\n{seen}");
    let reply = tokio::task::spawn_blocking(move || ai.complete(CHARADES_SYSTEM, &user))
        .await
        .map_err(|_| ApiError::internal())?
        .map_err(|e| {
            eprintln!("charades more: {e}");
            ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable")
        })?;
    let Some(value) = ai::extract_json(&reply) else {
        return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
    };
    let mut known: HashSet<String> = rows.iter().map(|(p, _)| p.to_lowercase()).collect();
    let mut clean: Vec<(String, String)> = Vec::new();
    for item in value
        .get("words")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
    {
        let Some(prompt) = text(&item, "prompt", 48) else {
            continue;
        };
        let Some(hint) = text(&item, "hint", 80) else {
            continue;
        };
        if prompt.split(' ').count() > 4 || prompt.contains('#') {
            continue;
        }
        if !known.insert(prompt.to_lowercase()) {
            continue;
        }
        clean.push((prompt, hint));
    }
    if clean.is_empty() {
        return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
    }
    for (prompt, hint) in clean.iter().take(12) {
        let id = format!("ai-word-{}", &Uuid::new_v4().simple().to_string()[..10]);
        sqlx::query(
            "INSERT INTO charades_words (id, couple_id, prompt, hint, source)
             VALUES ($1,$2,$3,$4,'ai')",
        )
        .bind(&id)
        .bind(couple_id)
        .bind(prompt)
        .bind(hint)
        .execute(&state.pool)
        .await?;
    }
    let mut out = charades_words(State(state.clone()), auth).await?.0;
    out["added"] = json!(clean.len().min(12));
    Ok((StatusCode::CREATED, Json(out)))
}

#[cfg(test)]
mod tests {
    use super::text;
    use serde_json::json;

    #[test]
    fn normalises_and_bounds_text() {
        assert_eq!(
            text(&json!({"t":"  a   b "}), "t", 5).as_deref(),
            Some("a b")
        );
        assert!(text(&json!({"t":"abcdef"}), "t", 5).is_none());
        assert!(text(&json!({"t":""}), "t", 5).is_none());
    }
}
