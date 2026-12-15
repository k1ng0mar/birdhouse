//! FCM wake-up sender (audit M2). Payloads carry only a type and an
//! opaque id, never note text, names, answers, or location: the app
//! fetches content from this server after wake-up and composes any
//! notification text locally. Data-only messages (no `notification`
//! block), high priority so a killed app still wakes.
//!
//! Credentials: FCM_SERVICE_ACCOUNT_FILE points at the Firebase service
//! account JSON (0600, like a database password). Unset or unreadable
//! means push is disabled and sends are no-ops; the core loop never
//! depends on Google being reachable. FCM_PROJECT_ID overrides the
//! project_id in the file. FCM_API_BASE overrides the FCM host
//! (default https://fcm.googleapis.com) for testing against a mock.
//!
//! Auth is the standard OAuth2 JWT-bearer grant: a short-lived RS256
//! JWT signed with the service account key (ring), exchanged at the
//! file's token_uri, cached until shortly before expiry.
use serde_json::{json, Value};
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

pub struct PushSender {
    project_id: String,
    client_email: String,
    token_uri: String,
    api_base: String,
    key_pair: ring::signature::RsaKeyPair,
    agent: ureq::Agent,
    cached_token: Mutex<Option<(String, Instant)>>,
}

pub enum SendOutcome {
    Sent,
    /// FCM says this registration token is dead; caller deletes the row.
    TokenDead,
    Failed,
}

impl PushSender {
    /// None (disabled) when FCM_SERVICE_ACCOUNT_FILE is unset. A set but
    /// broken file also disables, loudly in the log, rather than taking
    /// the whole service down over push.
    pub fn from_env() -> Option<Self> {
        let Some(path) = std::env::var("FCM_SERVICE_ACCOUNT_FILE")
            .ok()
            .filter(|v| !v.trim().is_empty())
        else {
            println!("fcm push disabled (FCM_SERVICE_ACCOUNT_FILE unset)");
            return None;
        };
        match Self::load(&path) {
            Ok(sender) => {
                println!("fcm push enabled (project {})", sender.project_id);
                Some(sender)
            }
            Err(e) => {
                eprintln!("fcm push disabled: {e}");
                None
            }
        }
    }

    fn load(path: &str) -> Result<Self, String> {
        let raw = std::fs::read_to_string(path)
            .map_err(|e| format!("cannot read FCM_SERVICE_ACCOUNT_FILE: {e}"))?;
        let doc: Value = serde_json::from_str(&raw)
            .map_err(|_| "service account file is not JSON".to_string())?;
        let field = |k: &str| {
            doc.get(k)
                .and_then(|v| v.as_str())
                .map(|s| s.to_string())
                .ok_or_else(|| format!("service account file missing {k}"))
        };
        let project_id = std::env::var("FCM_PROJECT_ID")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .map(Ok)
            .unwrap_or_else(|| field("project_id"))?;
        let client_email = field("client_email")?;
        let token_uri = field("token_uri")
            .unwrap_or_else(|_| "https://oauth2.googleapis.com/token".to_string());
        let pem = field("private_key")?;
        let der = pem_to_der(&pem).ok_or("service account private_key is not valid PEM")?;
        let key_pair = ring::signature::RsaKeyPair::from_pkcs8(&der)
            .map_err(|_| "service account private_key is not an RSA PKCS#8 key".to_string())?;
        let api_base = std::env::var("FCM_API_BASE")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .unwrap_or_else(|| "https://fcm.googleapis.com".to_string())
            .trim_end_matches('/')
            .to_string();
        let agent = ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(10)))
            .http_status_as_error(false)
            .build()
            .new_agent();
        Ok(Self {
            project_id,
            client_email,
            token_uri,
            api_base,
            key_pair,
            agent,
            cached_token: Mutex::new(None),
        })
    }

    fn access_token(&self) -> Result<String, String> {
        {
            let cache = self.cached_token.lock().unwrap();
            if let Some((token, expiry)) = cache.as_ref() {
                if *expiry > Instant::now() + Duration::from_secs(60) {
                    return Ok(token.clone());
                }
            }
        }
        let jwt = self.sign_jwt()?;
        let mut resp = self
            .agent
            .post(&self.token_uri)
            .send_form([
                ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
                ("assertion", jwt.as_str()),
            ])
            .map_err(|e| format!("oauth token request failed: {e}"))?;
        let status = resp.status().as_u16();
        let body: Value = resp
            .body_mut()
            .read_json()
            .map_err(|_| format!("oauth token response unreadable (http {status})"))?;
        if status != 200 {
            return Err(format!("oauth token exchange rejected (http {status})"));
        }
        let token = body
            .get("access_token")
            .and_then(|v| v.as_str())
            .ok_or("oauth token response has no access_token")?
            .to_string();
        let ttl = body
            .get("expires_in")
            .and_then(|v| v.as_u64())
            .unwrap_or(3600);
        *self.cached_token.lock().unwrap() =
            Some((token.clone(), Instant::now() + Duration::from_secs(ttl)));
        Ok(token)
    }

    fn sign_jwt(&self) -> Result<String, String> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(|_| "system clock before epoch")?
            .as_secs();
        let header = json!({ "alg": "RS256", "typ": "JWT" });
        let claims = json!({
            "iss": self.client_email,
            "scope": "https://www.googleapis.com/auth/firebase.messaging",
            "aud": self.token_uri,
            "iat": now,
            "exp": now + 3600,
        });
        let signing_input = format!(
            "{}.{}",
            base64_url(header.to_string().as_bytes()),
            base64_url(claims.to_string().as_bytes())
        );
        let rng = ring::rand::SystemRandom::new();
        let mut signature = vec![0u8; self.key_pair.public().modulus_len()];
        self.key_pair
            .sign(
                &ring::signature::RSA_PKCS1_SHA256,
                &rng,
                signing_input.as_bytes(),
                &mut signature,
            )
            .map_err(|_| "jwt signing failed")?;
        Ok(format!("{signing_input}.{}", base64_url(&signature)))
    }

    /// Send one wake-up. Blocking HTTP: call from spawn_blocking.
    /// `kind` and `opaque_id` are the entire payload (audit M2).
    pub fn send(&self, device_token: &str, kind: &str, opaque_id: &str) -> SendOutcome {
        let access = match self.access_token() {
            Ok(t) => t,
            Err(e) => {
                eprintln!("push {kind} failed: {e}");
                return SendOutcome::Failed;
            }
        };
        let url = format!(
            "{}/v1/projects/{}/messages:send",
            self.api_base, self.project_id
        );
        let payload = json!({
            "message": {
                "token": device_token,
                "data": crate::security::push_payload(kind, opaque_id),
                "android": { "priority": "high" },
            }
        });
        let result = self
            .agent
            .post(&url)
            .header("Authorization", &format!("Bearer {access}"))
            .send_json(&payload);
        match result {
            Ok(mut resp) => {
                let status = resp.status().as_u16();
                if status == 200 {
                    return SendOutcome::Sent;
                }
                let body = resp.body_mut().read_to_string().unwrap_or_default();
                // Log status + kind only; the body can echo the token.
                eprintln!("push {kind} rejected by fcm (http {status})");
                if status == 404 || body.contains("UNREGISTERED") {
                    SendOutcome::TokenDead
                } else {
                    SendOutcome::Failed
                }
            }
            Err(e) => {
                eprintln!("push {kind} failed: {e}");
                SendOutcome::Failed
            }
        }
    }
}

// ---------- base64 (small, standard; avoids another dependency) ----------

const B64: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const B64_URL: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

fn base64_encode(data: &[u8], alphabet: &[u8], pad: bool) -> String {
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let b = [
            chunk[0] as u32,
            *chunk.get(1).unwrap_or(&0) as u32,
            *chunk.get(2).unwrap_or(&0) as u32,
        ];
        let n = (b[0] << 16) | (b[1] << 8) | b[2];
        out.push(alphabet[(n >> 18) as usize & 63] as char);
        out.push(alphabet[(n >> 12) as usize & 63] as char);
        if chunk.len() > 1 {
            out.push(alphabet[(n >> 6) as usize & 63] as char);
        } else if pad {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(alphabet[n as usize & 63] as char);
        } else if pad {
            out.push('=');
        }
    }
    out
}

fn base64_url(data: &[u8]) -> String {
    base64_encode(data, B64_URL, false)
}

fn base64_decode(s: &str) -> Option<Vec<u8>> {
    let mut vals = Vec::new();
    for c in s.bytes() {
        if c == b'=' {
            break;
        }
        let v = B64.iter().position(|&x| x == c)? as u32;
        vals.push(v);
    }
    let mut out = Vec::new();
    for chunk in vals.chunks(4) {
        if chunk.len() < 2 {
            return None;
        }
        let n = chunk.iter().fold(0u32, |acc, v| (acc << 6) | v) << (6 * (4 - chunk.len()));
        out.push((n >> 16) as u8);
        if chunk.len() > 2 {
            out.push((n >> 8) as u8);
        }
        if chunk.len() > 3 {
            out.push(n as u8);
        }
    }
    Some(out)
}

fn pem_to_der(pem: &str) -> Option<Vec<u8>> {
    let body: String = pem
        .lines()
        .filter(|l| !l.starts_with("-----"))
        .collect::<Vec<_>>()
        .join("");
    base64_decode(body.trim())
}
