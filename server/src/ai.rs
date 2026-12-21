//! Text generation through an OpenAI-compatible chat endpoint (the owner's
//! router). Optional: with AI_BASE_URL unset the features that use it say
//! so and the rest of the app is unchanged.
//!
//! What leaves the server: the fixed instructions below and generic idea
//! text the house has already seen or liked. Never names, notes, answers,
//! locations or anything a partner wrote.
//!
//! AI_BASE_URL   e.g. https://router.example/v1 (no trailing /chat/...)
//! AI_API_KEY    bearer token for that endpoint (secret, .env only)
//! AI_MODEL      model or pool name, default "chat"
use serde_json::{json, Value};
use std::time::Duration;

pub struct AiConfig {
    base_url: String,
    api_key: String,
    model: String,
    agent: ureq::Agent,
}

impl AiConfig {
    pub fn from_env() -> Option<Self> {
        let base_url = std::env::var("AI_BASE_URL")
            .ok()
            .map(|v| v.trim().trim_end_matches('/').to_string())
            .filter(|v| !v.is_empty())?;
        if !base_url.starts_with("https://") {
            eprintln!("ai disabled: AI_BASE_URL must be https");
            return None;
        }
        let api_key = std::env::var("AI_API_KEY").unwrap_or_default();
        let model = std::env::var("AI_MODEL")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .unwrap_or_else(|| "chat".to_string());
        let agent = ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(75)))
            .http_status_as_error(false)
            .build()
            .new_agent();
        println!("ai enabled (model {model})");
        Some(Self {
            base_url,
            api_key,
            model,
            agent,
        })
    }

    /// One chat completion. Blocking: call from spawn_blocking.
    pub fn complete(&self, system: &str, user: &str) -> Result<String, String> {
        let body = json!({
            "model": self.model,
            "messages": [
                { "role": "system", "content": system },
                { "role": "user", "content": user },
            ],
            "temperature": 0.9,
            "max_tokens": 1800,
        });
        let mut req = self
            .agent
            .post(&format!("{}/chat/completions", self.base_url))
            .header("content-type", "application/json");
        if !self.api_key.is_empty() {
            req = req.header("authorization", &format!("Bearer {}", self.api_key));
        }
        let mut resp = req
            .send(body.to_string())
            .map_err(|e| format!("ai request failed: {e}"))?;
        let status = resp.status().as_u16();
        let value: Value = resp
            .body_mut()
            .read_json()
            .map_err(|_| format!("ai response unreadable (http {status})"))?;
        if status != 200 {
            return Err(format!("ai rejected the request (http {status})"));
        }
        value["choices"][0]["message"]["content"]
            .as_str()
            .map(str::to_string)
            .ok_or_else(|| "ai response has no content".to_string())
    }
}

/// Pulls the first JSON object or array out of a model reply, which may
/// wrap it in prose or a code fence.
pub fn extract_json(text: &str) -> Option<Value> {
    if let Ok(v) = serde_json::from_str::<Value>(text.trim()) {
        return Some(v);
    }
    let start = text.find(['{', '['])?;
    let open = text.as_bytes()[start];
    let close = if open == b'{' { '}' } else { ']' };
    let end = text.rfind(close)?;
    if end <= start {
        return None;
    }
    serde_json::from_str(&text[start..=end]).ok()
}

#[cfg(test)]
mod tests {
    use super::extract_json;

    #[test]
    fn finds_json_inside_prose_and_fences() {
        let v = extract_json("Sure!\n```json\n{\"ideas\":[{\"title\":\"x\"}]}\n```").unwrap();
        assert_eq!(v["ideas"][0]["title"], "x");
        assert!(extract_json("no json here").is_none());
        assert_eq!(extract_json("[1,2]").unwrap()[1], 2);
    }
}
