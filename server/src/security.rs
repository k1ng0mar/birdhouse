//! Passwords, codes, tokens, rate limiting. Pure where possible so the
//! security decisions are unit-testable without a database.
use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::Argon2;
use rand_core::OsRng;
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::time::{Duration, Instant};
use uuid::Uuid;

// ---------- passwords / recovery codes (Argon2id) ----------

pub fn hash_secret(secret: &str) -> Result<String, String> {
    let salt = SaltString::generate(&mut OsRng);
    Argon2::default() // Argon2id, OWASP-ish default params in the argon2 crate
        .hash_password(secret.as_bytes(), &salt)
        .map(|h| h.to_string())
        .map_err(|e| e.to_string())
}

pub fn verify_secret(secret: &str, phc: &str) -> bool {
    match PasswordHash::new(phc) {
        Ok(parsed) => Argon2::default()
            .verify_password(secret.as_bytes(), &parsed)
            .is_ok(),
        Err(_) => false,
    }
}

/// A real Argon2id hash of a throwaway value, verified against when the
/// username does not exist so login timing does not enumerate users.
pub fn dummy_hash() -> &'static str {
    static DUMMY: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    DUMMY.get_or_init(|| hash_secret("dummy-password-for-timing").unwrap())
}

// ---------- opaque tokens & codes ----------

fn random_bytes(n: usize) -> Vec<u8> {
    use rand_core::RngCore;
    let mut buf = vec![0u8; n];
    OsRng.fill_bytes(&mut buf);
    buf
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// 256-bit opaque token. Only its SHA-256 hash is stored.
pub fn new_token() -> String {
    hex(&random_bytes(32))
}

pub fn token_hash(token: &str) -> String {
    hex(&Sha256::digest(token.trim().as_bytes()))
}

/// Structured auth-event audit trail (production-readiness observability
/// finding): one JSON line per security-relevant event. Never logs tokens,
/// codes or passwords; user ids belong in logs, never in metric labels.
pub fn audit(event: &str, user_id: Uuid, outcome: &str) {
    eprintln!(
        "{}",
        serde_json::json!({
            "type": "audit",
            "event": event,
            "user_id": user_id,
            "outcome": outcome,
            "at": chrono::Utc::now().to_rfc3339(),
        })
    );
}

/// Pairing alphabet excludes ambiguous characters (0/O, 1/I/L) per audit H1.
pub const CODE_ALPHABET: &[u8] = b"ABCDEFGHJKMNPQRSTUVWXYZ23456789"; // 31 chars
pub const PAIRING_CODE_LEN: usize = 8; // 31^8 ~= 8.5e11, rate-limited + locked at 20 fails

pub fn new_pairing_code() -> String {
    random_bytes(PAIRING_CODE_LEN)
        .iter()
        .map(|b| CODE_ALPHABET[(*b as usize) % CODE_ALPHABET.len()] as char)
        .collect()
}

/// Recovery code: 16 chars shown grouped XXXX-XXXX-XXXX-XXXX. Stored as an
/// Argon2id hash (looked up by username, so no deterministic hash needed).
pub fn new_recovery_code() -> String {
    let raw: String = random_bytes(16)
        .iter()
        .map(|b| CODE_ALPHABET[(*b as usize) % CODE_ALPHABET.len()] as char)
        .collect();
    raw.as_bytes()
        .chunks(4)
        .map(|c| std::str::from_utf8(c).unwrap())
        .collect::<Vec<_>>()
        .join("-")
}

/// Normalise user-typed codes: case-insensitive, separators ignored.
pub fn normalise_code(input: &str) -> String {
    input
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .map(|c| c.to_ascii_uppercase())
        .collect()
}

// ---------- validation ----------

pub fn valid_username(u: &str) -> bool {
    (3..=32).contains(&u.len())
        && u.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-'))
}

pub fn valid_password(p: &str) -> bool {
    (10..=256).contains(&p.chars().count())
}

// ---------- login lockout (per account, persisted) ----------

pub const LOCKOUT_THRESHOLD: i32 = 5;

/// Minutes to lock after `failures` consecutive failures; 0 = not locked.
/// 5 -> 1m, then doubling, capped at 60m.
pub fn lockout_minutes(failures: i32) -> i64 {
    if failures < LOCKOUT_THRESHOLD {
        0
    } else {
        (1i64 << (failures - LOCKOUT_THRESHOLD).min(6)).min(60)
    }
}

// ---------- refresh-token reuse decision ----------

#[derive(Debug, PartialEq, Eq)]
pub enum RefreshDecision {
    Rotate,
    /// Presented token was already rotated away: treat as theft, kill family.
    ReuseDetected,
    Reject,
}

pub fn refresh_decision(revoked_reason: Option<&str>, expired: bool) -> RefreshDecision {
    match revoked_reason {
        Some("rotated") => RefreshDecision::ReuseDetected,
        Some(_) => RefreshDecision::Reject,
        None if expired => RefreshDecision::Reject,
        None => RefreshDecision::Rotate,
    }
}

// ---------- in-memory rate limiter (single-instance VPS) ----------

/// Sliding-window limiter keyed by string (IP, or IP+route).
/// shortcut: in-memory, resets on restart and does not span instances;
/// fine for one process on one VPS, move to Postgres/Redis if that changes.
pub struct RateLimiter {
    hits: HashMap<String, Vec<Instant>>,
}

impl RateLimiter {
    pub fn new() -> Self {
        Self {
            hits: HashMap::new(),
        }
    }

    /// True if this attempt is allowed (and records it).
    pub fn allow(&mut self, key: &str, max: usize, window: Duration) -> bool {
        let now = Instant::now();
        let entry = self.hits.entry(key.to_string()).or_default();
        entry.retain(|t| now.duration_since(*t) < window);
        if entry.len() >= max {
            return false;
        }
        entry.push(now);
        // Opportunistic cleanup so the map cannot grow unbounded.
        if self.hits.len() > 10_000 {
            self.hits.retain(|_, v| !v.is_empty());
        }
        true
    }
}

impl Default for RateLimiter {
    fn default() -> Self {
        Self::new()
    }
}

// ---------- sealed-answer visibility (audit H4) ----------

/// The partner's answer may be serialised only when both answers exist.
pub fn partner_answer_visible(mine_exists: bool, partner_exists: bool) -> bool {
    mine_exists && partner_exists
}

/// In-sync percentage for a quiz both partners finished.
pub fn in_sync_percent(mine: &[i64], partner: &[i64]) -> Option<u32> {
    if mine.is_empty() || mine.len() != partner.len() {
        return None;
    }
    let same = mine.iter().zip(partner).filter(|(a, b)| a == b).count();
    Some((same * 100 / mine.len()) as u32)
}

/// FCM wake-up payload: type + opaque id only, never content (audit M2).
pub fn push_payload(kind: &str, opaque_id: &str) -> serde_json::Value {
    serde_json::json!({ "type": kind, "id": opaque_id })
}
