//! Date ideas: the deck, the votes, matches that land on the bucket list
//! by themselves, and fresh ideas written by the AI endpoint.
//!
//! GET  /v1/ideas        every idea this house can see, with both votes
//! POST /v1/ideas/vote   one vote; a new match adds the bucket item
//! POST /v1/ideas/more   asks the model for a few new ideas for this house
//!
//! The older GET /v1/ideas/state (votes only) stays in house.rs for apps
//! that have not updated yet.
use crate::error::{ApiError, ApiResult};
use crate::{AppState, AuthUser};
use axum::extract::State;
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

/// How many new ideas one request asks for, and how often a house may ask.
const BATCH: usize = 6;
const MORE_PER_DAY: usize = 8;

async fn list_json(state: &AppState, couple_id: Uuid, me: Uuid) -> ApiResult<Value> {
    // Spec R-1: the partner's like is revealed only after a confirmed
    // match (mutual like AND bucket commit). Pre-match the deck must not
    // leak it; partner_voted is dropped entirely (unused client-side, and
    // a vote occurrence is itself a leak).
    let rows: Vec<(String, String, Option<String>, String, bool, bool, bool)> = sqlx::query_as(
        "SELECT d.id, d.title, d.duration, d.source,
                coalesce(bool_or(v.user_id = $2 AND v.liked), false),
                coalesce(bool_or(v.user_id <> $2 AND v.liked), false),
                EXISTS(SELECT 1 FROM bucket_items b
                       WHERE b.couple_id = $1 AND b.idea_id = d.id)
         FROM date_ideas d
         LEFT JOIN date_idea_votes v ON v.idea_id = d.id AND v.couple_id = $1
         WHERE d.couple_id IS NULL OR d.couple_id = $1
         GROUP BY d.id
         ORDER BY d.created_at, d.id",
    )
    .bind(couple_id)
    .bind(me)
    .fetch_all(&state.pool)
    .await?;
    let voted: Vec<(String, bool)> =
        sqlx::query_as("SELECT idea_id, user_id = $2 FROM date_idea_votes WHERE couple_id = $1")
            .bind(couple_id)
            .bind(me)
            .fetch_all(&state.pool)
            .await?;
    let ideas: Vec<Value> = rows
        .iter()
        .map(|(id, title, duration, source, mine, theirs, confirmed)| {
            let i_voted = voted.iter().any(|(v, m)| v == id && *m);
            json!({
                "id": id, "title": title, "duration": duration, "source": source,
                "me": mine,
                // Reveal the partner's like only once the match is confirmed
                // by a bucket commit (spec R-1 / IxD §8 rule 2).
                "partner": *theirs && *confirmed,
                "i_voted": i_voted,
            })
        })
        .collect();
    Ok(json!({
        "ideas": ideas,
        "can_generate": state.ai.is_some(),
    }))
}

pub async fn list(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    Ok(Json(list_json(&state, couple_id, auth.user_id).await?))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct VoteBody {
    pub idea: String,
    pub liked: bool,
}

/// One vote, overwriting the last. When this vote makes the idea a match
/// and the idea is one the server knows, its bucket item is added in the
/// same request, once (bucket_items_idea_uniq). Answers with the house's
/// votes in the old shape plus `matched` and `bucket_added`, so the phone
/// can celebrate without a second round trip.
pub async fn vote(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(body): Json<VoteBody>,
) -> ApiResult<Json<Value>> {
    let couple_id = auth.require_couple()?;
    state.rate_limit(&format!("ideas:{}", auth.user_id), 600, 3600)?;
    if body.idea.is_empty() || body.idea.chars().count() > 64 {
        return Err(ApiError::bad_request("invalid_idea"));
    }
    let mut tx = state.pool.begin().await?;
    sqlx::query(
        "INSERT INTO date_idea_votes (couple_id, user_id, idea_id, liked)
         VALUES ($1,$2,$3,$4)
         ON CONFLICT (couple_id, user_id, idea_id)
         DO UPDATE SET liked = EXCLUDED.liked",
    )
    .bind(couple_id)
    .bind(auth.user_id)
    .bind(&body.idea)
    .bind(body.liked)
    .execute(&mut *tx)
    .await?;
    let likes: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM date_idea_votes
         WHERE couple_id = $1 AND idea_id = $2 AND liked",
    )
    .bind(couple_id)
    .bind(&body.idea)
    .fetch_one(&mut *tx)
    .await?;
    let matched = body.liked && likes >= 2;
    let mut bucket_added = false;
    if matched {
        // Spec R-14 / flow D: a matched idea id that no longer exists is a
        // visible 404, never a silent no-add (FB#13). The vote rolls back
        // with the error; the client refreshes the deck and shows it.
        let title: String = sqlx::query_scalar(
            "SELECT title FROM date_ideas
             WHERE id = $1 AND (couple_id IS NULL OR couple_id = $2)",
        )
        .bind(&body.idea)
        .bind(couple_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(ApiError::not_found)?;
        // bucket_items.title is CHECKed to 200 chars (0004_house.sql):
        // truncate once and use the same value for the exists check and
        // the insert so the two can never disagree.
        let title: String = title.chars().take(200).collect();
        // A bucket item the house already wrote by hand with the same
        // text counts as already there.
        let exists: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM bucket_items
              WHERE couple_id = $1 AND (idea_id = $2 OR title = $3))",
        )
        .bind(couple_id)
        .bind(&body.idea)
        .bind(&title)
        .fetch_one(&mut *tx)
        .await?;
        if !exists {
            let id = Uuid::new_v4();
            let res = sqlx::query(
                "INSERT INTO bucket_items (id, couple_id, author_id, title, idea_id)
                 VALUES ($1,$2,$3,$4,$5)
                 ON CONFLICT (couple_id, idea_id) WHERE idea_id IS NOT NULL DO NOTHING",
            )
            .bind(id)
            .bind(couple_id)
            .bind(auth.user_id)
            .bind(&title)
            .bind(&body.idea)
            .execute(&mut *tx)
            .await?;
            bucket_added = res.rows_affected() == 1;
        }
    }
    tx.commit().await?;
    if bucket_added {
        // Distinct type from a manual bucket add (house.rs) so push copy
        // can say "you both liked" only when that is actually true (R-4).
        state.notify_partner(couple_id, auth.user_id, "bucket_match", body.idea.clone());
        // The bucket list on the partner's open app reloads too.
        let _ = state.room(couple_id).send(crate::WsEnvelope {
            from: auth.user_id,
            msg: json!({ "type": "changed", "topic": "bucket", "id": null }),
        });
    }
    let mut out = list_json(&state, couple_id, auth.user_id).await?;
    out["matched"] = json!(matched);
    out["bucket_added"] = json!(bucket_added);
    Ok(Json(out))
}

const SYSTEM: &str = "You write date ideas for a couple in a long distance \
relationship. They live in different cities, sometimes different time \
zones, and meet over video calls and messages. Every idea must work with \
the two of them apart: on a call, doing the same thing in their own \
places, or sending something to each other. Make each idea concrete and \
specific enough to do tonight or this week, with one small twist that \
makes it theirs. Write one or two plain, warm sentences per idea, in the \
second person plural, like a friend suggesting it. No emoji, no \
exclamation marks, no hashtags, no lists inside an idea, no words like \
journey, magical, unforgettable, cozy, authentic or vibes. Do not repeat \
or lightly reword any idea you are shown. Do not give an idea a name or \
a title: write the suggestion itself, between 12 and 40 words, the way \
this one is written: \"Cook the same recipe, cameras on, the loser washes \
up on call.\" Reply with JSON only, in this shape: \
{\"ideas\":[{\"idea\":\"...\",\"duration\":\"About an hour\"}]}. \
duration is a short phrase like \"20 minutes\", \"One evening\" or \"A week\".";

/// Asks the model for [BATCH] new ideas for this house and stores the ones
/// that pass the checks. The prompt carries idea text only.
async fn generate(
    state: &AppState,
    auth: &AuthUser,
    liked_only: bool,
) -> ApiResult<(Vec<String>, Value)> {
    let couple_id = auth.require_couple()?;
    let Some(ai) = state.ai.clone() else {
        return Err(ApiError(StatusCode::SERVICE_UNAVAILABLE, "ai_disabled"));
    };
    if liked_only {
        state.rate_limit(&format!("ideas_weekly:{couple_id}"), 1, 7 * 86_400)?;
    } else {
        state.rate_limit(&format!("ideas_more:{couple_id}"), MORE_PER_DAY, 86_400)?;
    }
    let rows: Vec<(String, bool, bool)> = sqlx::query_as(
        "SELECT d.title,
                coalesce(bool_or(v.liked), false),
                coalesce(bool_and(NOT v.liked), false)
         FROM date_ideas d
         LEFT JOIN date_idea_votes v ON v.idea_id = d.id AND v.couple_id = $1
         WHERE d.couple_id IS NULL OR d.couple_id = $1
         GROUP BY d.id ORDER BY d.created_at DESC LIMIT 80",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await?;
    let liked: Vec<&str> = rows
        .iter()
        .filter(|r| r.1)
        .map(|r| r.0.as_str())
        .take(12)
        .collect();
    let passed: Vec<&str> = rows
        .iter()
        .filter(|r| r.2 && !r.1)
        .map(|r| r.0.as_str())
        .take(12)
        .collect();
    let seen: Vec<&str> = rows.iter().map(|r| r.0.as_str()).collect();
    let count = if liked_only { 1 } else { BATCH };
    let mut user = if liked_only {
        "Write one date idea for this week, based on what they liked.\n".to_string()
    } else {
        format!("Write {BATCH} new date ideas.\n")
    };
    if liked.is_empty() && liked_only {
        user.push_str(
            "\nThey have not liked any yet, so write something easy and warm for this week.\n",
        );
    }
    if !liked.is_empty() {
        user.push_str("\nThey liked these, so lean towards their spirit:\n");
        for t in &liked {
            user.push_str(&format!("- {t}\n"));
        }
    }
    if !passed.is_empty() {
        user.push_str("\nThey passed on these, so steer away from them:\n");
        for t in &passed {
            user.push_str(&format!("- {t}\n"));
        }
    }
    user.push_str("\nIdeas they already have (do not repeat):\n");
    for t in &seen {
        user.push_str(&format!("- {t}\n"));
    }
    let reply = tokio::task::spawn_blocking(move || ai.complete(SYSTEM, &user))
        .await
        .map_err(|_| ApiError::internal())?
        .map_err(|e| {
            eprintln!("ideas more: {e}");
            ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable")
        })?;
    let fresh = parse_ideas(&reply, &seen);
    if fresh.is_empty() {
        return Err(ApiError(StatusCode::BAD_GATEWAY, "ai_unavailable"));
    }
    let mut ids = Vec::new();
    for (title, duration) in fresh.into_iter().take(count) {
        let id = format!("ai-{}", &Uuid::new_v4().simple().to_string()[..12]);
        sqlx::query(
            "INSERT INTO date_ideas (id, couple_id, title, duration, source)
             VALUES ($1,$2,$3,$4,'ai')",
        )
        .bind(&id)
        .bind(couple_id)
        .bind(&title)
        .bind(&duration)
        .execute(&state.pool)
        .await?;
        ids.push(id);
    }
    let out = list_json(state, couple_id, auth.user_id).await?;
    Ok((ids, out))
}

pub async fn more(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let (ids, mut out) = generate(&state, &auth, false).await?;
    out["added"] = json!(ids.len());
    Ok((StatusCode::CREATED, Json(out)))
}

/// One new idea for this week, leaning on the ideas both partners liked.
/// One a week; it answers with `weekly_id` so the app can show it first.
pub async fn weekly(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<(StatusCode, Json<Value>)> {
    let (ids, mut out) = generate(&state, &auth, true).await?;
    out["weekly_id"] = json!(ids.first());
    Ok((StatusCode::CREATED, Json(out)))
}

/// The model's ideas that are usable: sane lengths, plain text, and not a
/// near copy of one the house already has.
pub fn parse_ideas(reply: &str, seen: &[&str]) -> Vec<(String, Option<String>)> {
    let Some(value) = crate::ai::extract_json(reply) else {
        return Vec::new();
    };
    let list = value
        .get("ideas")
        .and_then(Value::as_array)
        .or_else(|| value.as_array())
        .cloned()
        .unwrap_or_default();
    let norm = |s: &str| {
        s.chars()
            .filter(|c| c.is_alphanumeric())
            .collect::<String>()
            .to_lowercase()
    };
    let mut known: Vec<String> = seen.iter().map(|s| norm(s)).collect();
    let mut out = Vec::new();
    for item in list {
        let title = item
            .get("idea")
            .or_else(|| item.get("title"))
            .and_then(Value::as_str)
            .map(|s| s.split_whitespace().collect::<Vec<_>>().join(" "))
            .unwrap_or_default();
        let n = title.chars().count();
        // A name ("The Snack Tasting") is not an idea: it needs a verb and
        // enough words to do it from.
        if !(40..=300).contains(&n) || title.contains('#') || title.split(' ').count() < 8 {
            continue;
        }
        let key = norm(&title);
        if known.contains(&key) {
            continue;
        }
        known.push(key);
        let duration = item
            .get("duration")
            .and_then(Value::as_str)
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty() && s.chars().count() <= 40)
            .map(|s| {
                let mut c = s.chars();
                match c.next() {
                    Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
                    None => s,
                }
            });
        out.push((title, duration));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::parse_ideas;

    #[test]
    fn keeps_good_ideas_and_drops_repeats() {
        let reply = r#"{"ideas":[
            {"title":"Cook the same recipe, cameras on, the loser washes up on call.","duration":"2 hours"},
            {"title":"Too short"},
            {"title":"Write each other a postcard from a place you went today and post it.","duration":"a week"},
            {"title":"Write each other a postcard from a place you went today and post it!","duration":"a week"}
        ]}"#;
        let seen = ["Cook the same recipe, cameras on, the loser washes up on call."];
        let got = parse_ideas(reply, &seen);
        assert_eq!(got.len(), 1);
        assert!(got[0].0.starts_with("Write each other a postcard"));
        assert_eq!(got[0].1.as_deref(), Some("A week"));
    }
}
