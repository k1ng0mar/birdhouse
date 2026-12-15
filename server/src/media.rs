//! R2 media presigning (audit M1): private bucket, presigned PUT/GET to
//! one exact key, short expiry, content-length and content-type bound
//! into the signature for uploads. SigV4 is implemented directly (HMAC
//! over the sha2 crate already in the tree) rather than pulling an AWS
//! SDK for two operations. R2 is S3-compatible with region "auto" and
//! path-style addressing: {endpoint}/{bucket}/{key}.
//!
//! Disabled gracefully: if any R2_MEDIA_* variable is unset the config
//! is None and media endpoints answer 503 media_disabled. The media
//! bucket and token must be separate from the backup bucket/token
//! (HANDOVER.md); that is why the variables are named R2_MEDIA_*.
use chrono::{DateTime, Utc};
use sha2::{Digest, Sha256};

#[derive(Clone)]
pub struct MediaConfig {
    pub endpoint: String, // no trailing slash, e.g. https://<account>.r2.cloudflarestorage.com
    pub bucket: String,
    pub access_key_id: String,
    pub secret_access_key: String,
    pub presign_ttl_secs: u64,
}

impl MediaConfig {
    /// All four R2_MEDIA_* variables must be present and non-empty.
    pub fn from_env() -> Option<Self> {
        let get = |k: &str| std::env::var(k).ok().filter(|v| !v.trim().is_empty());
        let endpoint = get("R2_MEDIA_ENDPOINT")?.trim_end_matches('/').to_string();
        let bucket = get("R2_MEDIA_BUCKET")?;
        let access_key_id = get("R2_MEDIA_ACCESS_KEY_ID")?;
        let secret_access_key = get("R2_MEDIA_SECRET_ACCESS_KEY")?;
        // Audit M1: 5-15 minute expiry. Clamp whatever ops configured.
        let ttl = std::env::var("R2_MEDIA_PRESIGN_TTL_SECS")
            .ok()
            .and_then(|v| v.parse::<u64>().ok())
            .unwrap_or(600)
            .clamp(60, 900);
        let cfg = Self {
            endpoint,
            bucket,
            access_key_id,
            secret_access_key,
            presign_ttl_secs: ttl,
        };
        if cfg.host().is_none() {
            eprintln!("media disabled: R2_MEDIA_ENDPOINT is not a valid http(s) URL");
            return None;
        }
        Some(cfg)
    }

    fn host(&self) -> Option<String> {
        let rest = self
            .endpoint
            .strip_prefix("https://")
            .or_else(|| self.endpoint.strip_prefix("http://"))?;
        let host = rest.split('/').next()?;
        if host.is_empty() || host.contains(char::is_whitespace) {
            None
        } else {
            Some(host.to_string())
        }
    }

    /// Object key scoped per couple with a random name: no filename,
    /// no date, nothing guessable (audit M1, task requirement).
    pub fn object_key(couple_id: &str, media_id: &str) -> String {
        format!("couples/{couple_id}/{media_id}")
    }

    fn path(&self, key: &str) -> String {
        format!("/{}/{}", self.bucket, key)
    }

    /// Presigned URL for one method on one key. `extra_signed_headers`
    /// (content-length/content-type for uploads) become part of the
    /// signature: the client must send them exactly or R2 rejects.
    pub fn presign(
        &self,
        method: &str,
        key: &str,
        extra_signed_headers: &[(String, String)],
        now: DateTime<Utc>,
    ) -> String {
        let mut headers = vec![("host".to_string(), self.host().unwrap_or_default())];
        headers.extend(extra_signed_headers.iter().cloned());
        presign_url(
            method,
            &self.endpoint,
            &self.path(key),
            "auto",
            &self.access_key_id,
            &self.secret_access_key,
            self.presign_ttl_secs,
            &headers,
            now,
        )
    }

    /// Header-signed request (HEAD/DELETE) for server-side object checks.
    /// Returns headers to send, including Authorization.
    pub fn signed_headers(
        &self,
        method: &str,
        key: &str,
        now: DateTime<Utc>,
    ) -> Vec<(String, String)> {
        sign_headers(
            method,
            &self.host().unwrap_or_default(),
            &self.path(key),
            "auto",
            &self.access_key_id,
            &self.secret_access_key,
            now,
        )
    }

    pub fn object_url(&self, key: &str) -> String {
        format!("{}{}", self.endpoint, self.path(key))
    }
}

/// Upload allowlist and size caps. Memories/canvas are photos; mp4 for
/// short clips. Anything else is refused before a URL exists.
pub fn validate_upload(content_type: &str, content_length: i64) -> Result<(), &'static str> {
    const MIB: i64 = 1024 * 1024;
    let cap = match content_type {
        "image/jpeg" | "image/png" | "image/webp" | "image/heic" | "image/heif" => 25 * MIB,
        "video/mp4" | "video/quicktime" => 100 * MIB,
        _ => return Err("invalid_content_type"),
    };
    if content_length <= 0 || content_length > cap {
        return Err("invalid_content_length");
    }
    Ok(())
}

// ---------- SigV4 (pure; verified against the AWS published example) ----------

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn hmac_sha256(key: &[u8], data: &[u8]) -> Vec<u8> {
    const BLOCK: usize = 64;
    let mut k = if key.len() > BLOCK {
        Sha256::digest(key).to_vec()
    } else {
        key.to_vec()
    };
    k.resize(BLOCK, 0);
    let ipad: Vec<u8> = k.iter().map(|b| b ^ 0x36).collect();
    let opad: Vec<u8> = k.iter().map(|b| b ^ 0x5c).collect();
    let mut inner = Sha256::new();
    inner.update(&ipad);
    inner.update(data);
    let mut outer = Sha256::new();
    outer.update(&opad);
    outer.update(inner.finalize());
    outer.finalize().to_vec()
}

fn signing_key(secret: &str, date: &str, region: &str) -> Vec<u8> {
    let k_date = hmac_sha256(format!("AWS4{secret}").as_bytes(), date.as_bytes());
    let k_region = hmac_sha256(&k_date, region.as_bytes());
    let k_service = hmac_sha256(&k_region, b"s3");
    hmac_sha256(&k_service, b"aws4_request")
}

/// RFC 3986 unreserved characters stay; everything else %XX uppercase.
/// SigV4 canonicalisation requires this exact set (no '+' for space).
fn uri_encode(s: &str, keep_slash: bool) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char)
            }
            b'/' if keep_slash => out.push('/'),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn canonical_headers(headers: &[(String, String)]) -> (String, String) {
    let mut sorted: Vec<(String, String)> = headers
        .iter()
        .map(|(k, v)| (k.to_ascii_lowercase(), v.trim().to_string()))
        .collect();
    sorted.sort();
    sorted.dedup_by(|a, b| a.0 == b.0);
    let block = sorted
        .iter()
        .map(|(k, v)| format!("{k}:{v}\n"))
        .collect::<String>();
    let names = sorted
        .iter()
        .map(|(k, _)| k.as_str())
        .collect::<Vec<_>>()
        .join(";");
    (block, names)
}

fn signature(
    method: &str,
    canonical_path: &str,
    canonical_query: &str,
    headers: &[(String, String)],
    region: &str,
    secret: &str,
    now: DateTime<Utc>,
) -> (String, String) {
    // Returns (signature, signed_header_names).
    let (header_block, signed_names) = canonical_headers(headers);
    let canonical_request = format!(
        "{method}\n{}\n{canonical_query}\n{header_block}\n{signed_names}\nUNSIGNED-PAYLOAD",
        uri_encode(canonical_path, true)
    );
    let scope = format!("{}/{region}/s3/aws4_request", now.format("%Y%m%d"));
    let string_to_sign = format!(
        "AWS4-HMAC-SHA256\n{}\n{scope}\n{}",
        now.format("%Y%m%dT%H%M%SZ"),
        hex(&Sha256::digest(canonical_request.as_bytes()))
    );
    let key = signing_key(secret, &now.format("%Y%m%d").to_string(), region);
    (
        hex(&hmac_sha256(&key, string_to_sign.as_bytes())),
        signed_names,
    )
}

/// Query-string presigned URL. `base` is scheme://host (no path);
/// `canonical_path` is the decoded path, e.g. /bucket/couples/x/y.
#[allow(clippy::too_many_arguments)]
pub fn presign_url(
    method: &str,
    base: &str,
    canonical_path: &str,
    region: &str,
    access_key_id: &str,
    secret: &str,
    expires_secs: u64,
    headers: &[(String, String)],
    now: DateTime<Utc>,
) -> String {
    let (_, signed_names) = canonical_headers(headers);
    let credential = format!(
        "{access_key_id}/{}/{region}/s3/aws4_request",
        now.format("%Y%m%d")
    );
    // Query parameters sorted by name, values uri-encoded (SigV4 rule).
    let mut params = [
        (
            "X-Amz-Algorithm".to_string(),
            "AWS4-HMAC-SHA256".to_string(),
        ),
        ("X-Amz-Credential".to_string(), credential),
        (
            "X-Amz-Date".to_string(),
            now.format("%Y%m%dT%H%M%SZ").to_string(),
        ),
        ("X-Amz-Expires".to_string(), expires_secs.to_string()),
        ("X-Amz-SignedHeaders".to_string(), signed_names),
    ];
    params.sort();
    let canonical_query = params
        .iter()
        .map(|(k, v)| format!("{}={}", uri_encode(k, false), uri_encode(v, false)))
        .collect::<Vec<_>>()
        .join("&");
    let (sig, _) = signature(
        method,
        canonical_path,
        &canonical_query,
        headers,
        region,
        secret,
        now,
    );
    format!(
        "{base}{}?{canonical_query}&X-Amz-Signature={sig}",
        uri_encode(canonical_path, true)
    )
}

/// Authorization-header signing for server-to-R2 HEAD/DELETE.
pub fn sign_headers(
    method: &str,
    host: &str,
    canonical_path: &str,
    region: &str,
    access_key_id: &str,
    secret: &str,
    now: DateTime<Utc>,
) -> Vec<(String, String)> {
    let amz_date = now.format("%Y%m%dT%H%M%SZ").to_string();
    let headers = vec![
        ("host".to_string(), host.to_string()),
        (
            "x-amz-content-sha256".to_string(),
            "UNSIGNED-PAYLOAD".to_string(),
        ),
        ("x-amz-date".to_string(), amz_date.clone()),
    ];
    let (sig, signed_names) = signature(method, canonical_path, "", &headers, region, secret, now);
    let credential = format!(
        "{access_key_id}/{}/{region}/s3/aws4_request",
        now.format("%Y%m%d")
    );
    vec![
        (
            "Authorization".to_string(),
            format!(
                "AWS4-HMAC-SHA256 Credential={credential}, SignedHeaders={signed_names}, Signature={sig}"
            ),
        ),
        ("x-amz-content-sha256".to_string(), "UNSIGNED-PAYLOAD".to_string()),
        ("x-amz-date".to_string(), amz_date),
    ]
}
