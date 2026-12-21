//! Live changes: after any successful write, the partner's open sockets
//! get `{"type":"changed","topic":..,"id":..}` so their screens reload the
//! one thing that moved instead of waiting for a pull or a push.
//!
//! One layer covers every route, so a new write handler cannot forget to
//! announce itself. The event carries a topic and the path id only, never
//! content; the phone re-reads what it needs over the normal endpoints.
//! It goes to the couple's own room, the same one the canvas uses (H4).
use crate::{AppState, WsEnvelope};
use axum::extract::{Request, State};
use axum::http::Method;
use axum::middleware::Next;
use axum::response::Response;
use serde_json::json;
use std::sync::{Arc, Mutex};
use uuid::Uuid;

/// Filled by the AuthUser extractor: whose house a write touched. Set
/// before the handler runs, so an unlink still announces to the old room.
#[derive(Clone, Default)]
pub struct AuthSlot(pub Arc<Mutex<Option<(Uuid, Uuid)>>>);

pub async fn layer(State(state): State<AppState>, mut req: Request, next: Next) -> Response {
    if matches!(*req.method(), Method::GET | Method::HEAD | Method::OPTIONS) {
        return next.run(req).await;
    }
    let path = req.uri().path().to_string();
    let Some((topic, id)) = topic_for(&path) else {
        return next.run(req).await;
    };
    let slot = AuthSlot::default();
    req.extensions_mut().insert(slot.clone());
    let resp = next.run(req).await;
    if resp.status().is_success() {
        let who = *slot.0.lock().unwrap();
        if let Some((couple_id, user_id)) = who {
            let _ = state.room(couple_id).send(WsEnvelope {
                from: user_id,
                msg: json!({ "type": "changed", "topic": topic, "id": id }),
            });
        }
    }
    resp
}

/// Topic for a write path, or None for writes the partner never needs to
/// see (auth, push tokens, upload intents, the 20 Hz maze input, and the
/// timezone the phone re-sends on every refresh).
pub fn topic_for(path: &str) -> Option<(&'static str, Option<String>)> {
    let rest = path.strip_prefix("/v1/")?;
    let mut parts = rest.split('/');
    let head = parts.next()?;
    let second = parts.next();
    let id = second.map(str::to_string);
    let topic = match head {
        "notes" => "notes",
        "plans" => "plans",
        "bucket" => "bucket",
        "memories" => "memories",
        "drawings" => "drawings",
        "ideas" => "ideas",
        "location" => "location",
        "spark" => "spark",
        "quizzes" => "quiz",
        "charades" => "charades",
        "streak" => "streak",
        "advent" => "advent",
        "economy" | "shop" | "promises" | "pip" => "economy",
        "pairing" => "house",
        "me" if second == Some("anniversary") => "house",
        "games" => {
            if path.ends_with("/maze/input") || path.ends_with("/maze/beat") {
                return None;
            }
            if matches!(second, Some("characters") | Some("summary")) {
                return None;
            }
            "games"
        }
        _ => return None,
    };
    let id = match head {
        // Only the id-shaped segment, never a sub-route name.
        "games" | "notes" | "plans" | "bucket" | "memories" | "drawings" | "quizzes" => {
            id.filter(|s| !s.is_empty())
        }
        _ => None,
    };
    Some((topic, id))
}

#[cfg(test)]
mod tests {
    use super::topic_for;

    #[test]
    fn maps_writes_to_topics() {
        assert_eq!(topic_for("/v1/notes"), Some(("notes", None)));
        assert_eq!(
            topic_for("/v1/games/abc/turn"),
            Some(("games", Some("abc".into())))
        );
        assert_eq!(topic_for("/v1/games/abc/maze/input"), None);
        assert_eq!(topic_for("/v1/games/abc/maze/beat"), None);
        assert_eq!(
            topic_for("/v1/quizzes/love-1"),
            Some(("quiz", Some("love-1".into())))
        );
        assert_eq!(topic_for("/v1/shop/buy"), Some(("economy", None)));
        assert_eq!(topic_for("/v1/me/timezone"), None);
        assert_eq!(topic_for("/v1/me/anniversary"), Some(("house", None)));
        assert_eq!(topic_for("/v1/auth/login"), None);
        assert_eq!(topic_for("/v1/push/register"), None);
        assert_eq!(topic_for("/v1/media/presign-upload"), None);
    }
}
