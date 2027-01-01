//! WebSocket: presence + canvas stroke/text relay + live-game relay.
//! Auth happens in the AuthUser extractor before upgrade; room membership
//! comes from the session's couple, never from a client join message (H4).
use crate::error::{ApiError, ApiResult};
use crate::{AppState, AuthUser, WsEnvelope};
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::State;
use axum::response::Response;
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::time::Duration;
use uuid::Uuid;

const MAX_MSG_BYTES: usize = 16 * 1024;
const MAX_MSGS_PER_MIN: usize = 900; // strokes are chatty; still bounded

pub async fn ws_handler(
    State(state): State<AppState>,
    auth: AuthUser,
    ws: WebSocketUpgrade,
) -> ApiResult<Response> {
    let couple_id = auth.require_couple()?;
    Ok(ws
        .max_message_size(MAX_MSG_BYTES)
        .on_upgrade(move |socket| handle(socket, state, auth, couple_id)))
}

fn presence_msg(state: &AppState, couple_id: Uuid, me: Uuid) -> Value {
    let presence = state.presence.lock().unwrap();
    let partner_online = presence
        .iter()
        .any(|((c, u), n)| *c == couple_id && *u != me && *n > 0);
    json!({ "type": "presence", "partner_online": partner_online })
}

async fn handle(socket: WebSocket, state: AppState, auth: AuthUser, couple_id: Uuid) {
    let room = state.room(couple_id);
    let mut rx = room.subscribe();
    let (mut sender, mut receiver) = socket.split();

    {
        let mut p = state.presence.lock().unwrap();
        *p.entry((couple_id, auth.user_id)).or_insert(0) += 1;
    }
    let _ = room.send(WsEnvelope {
        from: auth.user_id,
        msg: json!({ "type": "presence", "partner_online": true }),
    });

    // Greet with presence + recent canvas so a reconnect sees the doodle.
    let _ = sender
        .send(Message::Text(
            presence_msg(&state, couple_id, auth.user_id)
                .to_string()
                .into(),
        ))
        .await;
    if let Ok(events) = recent_canvas(&state, couple_id, auth.user_id).await {
        let _ = sender
            .send(Message::Text(
                json!({ "type": "canvas_snapshot", "events": events })
                    .to_string()
                    .into(),
            ))
            .await;
    }

    let mut msg_times: Vec<std::time::Instant> = Vec::new();
    loop {
        tokio::select! {
            incoming = receiver.next() => {
                match incoming {
                    Some(Ok(Message::Text(text))) => {
                        let now = std::time::Instant::now();
                        msg_times.retain(|t| now.duration_since(*t) < Duration::from_secs(60));
                        if msg_times.len() >= MAX_MSGS_PER_MIN {
                            break; // flooding: drop the connection
                        }
                        msg_times.push(now);
                        if let Some(action) = accept_client_msg(&state, &auth, couple_id, &text).await {
                            match action {
                                ClientMsg::Relay(env) => {
                                    let _ = room.send(env);
                                }
                                ClientMsg::Pong => {
                                    let pong = json!({ "type": "pong", "from": auth.user_id });
                                    if sender
                                        .send(Message::Text(pong.to_string().into()))
                                        .await
                                        .is_err()
                                    {
                                        break;
                                    }
                                }
                            }
                        }
                    }
                    Some(Ok(Message::Ping(payload))) => {
                        if sender.send(Message::Pong(payload)).await.is_err() { break; }
                    }
                    Some(Ok(Message::Close(_))) | None => break,
                    Some(Err(_)) => break,
                    _ => {}
                }
            }
            outgoing = rx.recv() => {
                match outgoing {
                    Ok(env) if env.from != auth.user_id => {
                        if sender.send(Message::Text(env.msg.to_string().into())).await.is_err() {
                            break;
                        }
                    }
                    Ok(_) => {} // own message, already rendered locally
                    Err(_) => break, // lagged/closed room
                }
            }
            // Idle timeout: presence must not lie about a dead connection.
            _ = tokio::time::sleep(Duration::from_secs(120)) => break,
        }
    }

    let partner_still_here = {
        let mut p = state.presence.lock().unwrap();
        if let Some(n) = p.get_mut(&(couple_id, auth.user_id)) {
            *n = n.saturating_sub(1);
        }
        p.get(&(couple_id, auth.user_id)).copied().unwrap_or(0) > 0
    };
    if !partner_still_here {
        let _ = room.send(WsEnvelope {
            from: auth.user_id,
            msg: json!({ "type": "presence", "partner_online": false }),
        });
    }
}

/// What one client message asks the connection to do.
enum ClientMsg {
    Relay(WsEnvelope),
    /// Reply to this socket only; the room never sees a pong.
    Pong,
}

/// Validate and persist a client message; returns what to do with it.
/// Unknown types and oversized payloads are dropped, never relayed.
/// Any couple_id in the payload is ignored: the room is the session's.
async fn accept_client_msg(
    state: &AppState,
    auth: &AuthUser,
    couple_id: Uuid,
    text: &str,
) -> Option<ClientMsg> {
    if text.len() > MAX_MSG_BYTES {
        return None;
    }
    let value: Value = serde_json::from_str(text).ok()?;
    let kind = value.get("type")?.as_str()?;
    match kind {
        "stroke" | "text" | "clear" => {
            let payload = value.get("payload").cloned().unwrap_or_else(|| json!({}));
            // A clear replaces the doodle: drop what came before so the
            // table does not grow forever and a reconnect replays only
            // strokes drawn after the clear.
            if kind == "clear" {
                let _ = sqlx::query("DELETE FROM canvas_events WHERE couple_id=$1")
                    .bind(couple_id)
                    .execute(&state.pool)
                    .await;
            }
            let _ = sqlx::query(
                "INSERT INTO canvas_events (id, couple_id, author_id, kind, payload, day)
                 VALUES ($1,$2,$3,$4,$5,$6)",
            )
            .bind(Uuid::new_v4())
            .bind(couple_id)
            .bind(auth.user_id)
            .bind(kind)
            .bind(&payload)
            .bind(auth.today(&state.config))
            .execute(&state.pool)
            .await;
            Some(ClientMsg::Relay(WsEnvelope {
                from: auth.user_id,
                msg: json!({
                    "type": kind,
                    "from": auth.user_id,
                    "payload": payload,
                }),
            }))
        }
        // Op-based undo (spec R-25): delete one item, and only this
        // author's — the server enforces per-author undo, so a client
        // cannot erase its partner's strokes even if it tried. The item id
        // travels inside the JSONB payload, so no schema change is needed.
        "undo" => {
            let payload = value.get("payload").cloned().unwrap_or_else(|| json!({}));
            if let Some(item_id) = payload.get("item_id").and_then(|v| v.as_str()) {
                let _ = sqlx::query(
                    "DELETE FROM canvas_events
                     WHERE couple_id=$1 AND author_id=$2 AND payload->>'item_id'=$3",
                )
                .bind(couple_id)
                .bind(auth.user_id)
                .bind(item_id)
                .execute(&state.pool)
                .await;
            }
            Some(ClientMsg::Relay(WsEnvelope {
                from: auth.user_id,
                msg: json!({
                    "type": "undo",
                    "from": auth.user_id,
                    "payload": payload,
                }),
            }))
        }
        // Live games (table tennis, sling puck, ...): relayed to the
        // partner in the session's room, never persisted. Turn-based
        // state lives in the games endpoints; this is the fast path.
        // The room is couple-scoped by construction, so a payload
        // cannot reach another couple (audit H4).
        "game" => {
            let payload = value.get("payload").cloned().unwrap_or_else(|| json!({}));
            Some(ClientMsg::Relay(WsEnvelope {
                from: auth.user_id,
                msg: json!({
                    "type": "game",
                    "from": auth.user_id,
                    "payload": payload,
                }),
            }))
        }
        "ping" => Some(ClientMsg::Pong),
        _ => None,
    }
}

async fn recent_canvas(state: &AppState, couple_id: Uuid, me: Uuid) -> ApiResult<Vec<Value>> {
    let rows: Vec<(Uuid, String, Value)> = sqlx::query_as(
        "SELECT author_id, kind, payload FROM (
             SELECT author_id, kind, payload, created_at FROM canvas_events
             WHERE couple_id=$1
               AND created_at >= COALESCE(
                   (SELECT max(created_at) FROM canvas_events
                    WHERE couple_id=$1 AND kind = 'clear'),
                   '-infinity'::timestamptz)
             ORDER BY created_at DESC LIMIT 200
         ) recent ORDER BY created_at ASC",
    )
    .bind(couple_id)
    .fetch_all(&state.pool)
    .await
    .map_err(ApiError::from)?;
    Ok(rows
        .into_iter()
        .map(|(author, kind, payload)| {
            json!({ "type": kind, "from": author, "mine": author == me, "payload": payload })
        })
        .collect())
}
