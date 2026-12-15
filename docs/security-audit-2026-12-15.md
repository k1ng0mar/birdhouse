# Birdhouse security audit, 2026-12-15

Cloud-weighted audit. Scope: the Flutter repo as it stands, plus the planned
architecture (Rust backend on Umar's US VPS, Postgres on the same box,
Cloudflare R2 media with presigned uploads, Firebase push wake-up only,
invite-code pairing, anonymous account upgrading later, WebSocket live games,
Android Glance widgets, while-using location sharing).

Calibration: private project for two people. No pricing, no ads, privacy is
the differentiator. Severity is judged by one question: does this expose the
couple's private data (notes, doodles, answers, photos, location) to anyone
else, or let a stranger into the house? Findings are ranked. Design findings
are marked as such; nothing below was tested against a live system, because
the backend does not exist yet.

## Summary

The repo today is clean: no secrets, no network code, no storage, no
permissions in the release manifest. Almost all real risk sits in the cloud
design decisions that are about to be built. The three that matter most:
pairing-code guessing, anonymous-account token handling, and the single VPS
holding the database, the backups, and every secret. Get those right and the
rest is routine hardening.

Counts: 0 critical, 4 high, 7 medium, 6 low/informational.

## Cloud findings

### H1. Pairing code brute force (design, high)

A 6-character code is the only thing between a stranger and a couple's house
during its 24-hour life. If the alphabet is uppercase letters plus digits,
that is about 2.2 billion combinations, which sounds safe and is not the
point: the attack is online guessing against the join endpoint, and without
rate limiting an attacker can try millions of codes a day across many
accounts. Worse, codes are created often (every new couple, every re-pair),
so at any moment many live codes exist and any hit wins a house.

Fix, all server-side: rate limit join attempts per IP and per code (for
example 5 attempts per 15 minutes per IP, lock the code after 20 failed
attempts total and tell the creator to regenerate), single-use codes, store
only a hash of the code in Postgres, generate with a CSPRNG, exclude
ambiguous characters, and log failed joins. Consider 8 characters; the UX
cost is small and the space grows 1000x. The current UI accepts any input
and pairs unconditionally (`lib/pairing_page.dart`, `onPaired` fires on tap);
that is fine as a mock, but it must never ship wired to anything real.

### H2. Anonymous account token is the whole identity (design, high)

Invite-first with an anonymous account means the device token is the account.
Whoever holds it is that partner: full read of notes, answers, photos,
location. There is no password to reset and no second factor. Token theft
paths: phone backup extraction, a lost or sold phone, malware, a token
leaking into logs or crash reports.

Fix: short-lived access tokens (minutes to an hour) plus rotating refresh
tokens with reuse detection (a replayed old refresh token revokes the
family), tokens in Android Keystore-backed storage (flutter_secure_storage),
never in SharedPreferences or widget shared data, never logged. Upgrading to
email/Google must re-authenticate and revoke anonymous sessions. Add a
"sign out everywhere" that actually revokes server-side. Device binding
(Android Keystore key attestation) is optional polish; rotation plus secure
storage is the baseline.

### H3. One VPS holds database, backups, and secrets (design, high)

Postgres, the Rust service, R2 credentials, the FCM service-account key, and
(presumably) backups all on one the available RAM box that also runs other light services.
One compromise, one bad deploy, or one disk failure takes everything,
including the ability to recover. Other services on the box widen the attack
surface: a vulnerability in anything else running there is a path to the
couple's data.

Fix: Postgres bound to localhost or a Unix socket only, never 5432 exposed;
dedicated Unix user for the Birdhouse service with no sudo and no access to
other services' files; secrets in a root-owned env file (0600) or systemd
credentials, never in the repo or the binary; encrypted backups shipped off
the box (R2 with a separate, write-only token, or another provider) with a
tested restore; automatic security updates on, unattended-upgrades for the
OS, and a monthly look at what else is listening (`ss -tlnp`). Firewall
default-deny inbound except 22 (key-only, ideally moved or allowlisted),
80, and 443.

### H4. Partner-data isolation must be enforced server-side, everywhere (design, high)

Every object (note, doodle, answer, photo, plan, game) belongs to a couple.
The classic failure is an endpoint or WebSocket handler that trusts a
couple_id or object id from the client. With sequential ids, one partner of
couple A reads couple B's notes by incrementing a number. The same applies
to hidden answers: "answers stay hidden until both finish" must be a server
rule, not a UI rule, or a modified client (or a curious partner with a proxy)
reads the sealed answer early, which breaks the core mechanic and the trust
promise.

Fix: derive couple_id from the authenticated session on every request and
every WebSocket message, never from the payload; use unguessable ids (UUIDv4
or ULID) for objects; authorisation check in one shared layer, with tests
that try cross-couple access on each endpoint; sealed answers are not sent
to the other client at all until both are in, not sent-and-hidden. WebSocket
upgrade must authenticate before joining any room, and room membership must
come from the session, not a join message.

### M1. R2 presigned URLs (design, medium)

Presigned upload URLs are bearer credentials. Risks: long expiry, scope
wider than one object, predictable object keys (couple id plus filename),
public bucket or public dev URL left enabled, and one all-powerful R2 token
used by the server for everything.

Fix: bucket private, no public access, no r2.dev URL; presigned PUT scoped
to one exact key with 5 to 15 minute expiry and a content-length limit;
keys are random UUIDs, no names or dates in the key; downloads also
presigned short-lived or proxied through the server after an auth check;
server's R2 token scoped to this bucket only, separate token for backups,
rotate both yearly or on suspicion. Validate content type and size
server-side after upload before the object is shown to the partner.

### M2. Firebase push payload and keys (design, medium)

FCM data payloads transit Google infrastructure and can surface on lock
screens. A payload containing "Leo: saved you the last mango" leaks the note
to Google and to anyone holding the phone. The FCM service-account key on
the VPS can send pushes to every device if stolen.

Fix: payload carries only a type and an opaque id ("note", "spark",
"game_turn"), never message text, names, or locations; the app fetches
content from the VPS after wake-up. Notification display text is composed
locally. Service-account key treated like the database password: 0600,
off-box backup encrypted, rotate if the box is ever suspected. The
google-services.json in the app is not a secret (it identifies the project),
but restrict the API key in Google Cloud console to the app's package and
signing fingerprint anyway, and disable unused Firebase services (no
Analytics, no Crashlytics with breadcrumbs of private content; that would
break the no-session-replay stance).

### M3. Widget and lock-screen exposure (design, medium)

Widgets are the product, and they show partner notes and doodles on the home
screen, readable by anyone holding the unlocked-or-not phone. home_widget
passes data through SharedPreferences, which is plaintext app-private storage,
also readable via backup extraction on some setups. Glance widgets render
from that data with no auth.

Fix: treat widget data as public-on-device: cap what widgets show (note text
is the point, but make it a setting, with a "hide note text" option that
shows only "Leo left you a note"), never put tokens or location in widget
shared data, exclude widget prefs from Android backup (see L2), and offer a
biometric app lock for opening the app itself. This is a product choice as
much as a security one; the default should favour the couple's privacy story.

### M4. Location sharing (design, medium)

While-using only and mutual is the right stance. Risks: location history
accumulating server-side by default, precise coordinates stored when a city
or distance would do, one partner's off switch not actually stopping
collection, and location leaking into logs, pushes, or widget data.

Fix: store only the latest position per partner, overwritten, no history
table; round or truncate precision to what the feature needs (distance and
city, not metres); off means the client stops sending and the server deletes
the stored point; location never in push payloads, logs, or widgets; the
permission ask happens in context with a plain explanation, matching the
borrowings doc. Distance between partners can be computed server-side from
the two latest points and only the distance shared, if exact position is not
a feature.

### M5. TLS and the Cloudflare layer (design, medium)

Caddy gives automatic HTTPS, which is good. Risks: Cloudflare proxy in front
terminating TLS and seeing plaintext (fine if chosen knowingly, but then
"data on a box you own" is weaker), origin IP exposed via DNS history or
other subdomains letting attackers bypass Cloudflare, WebSocket through
Cloudflare needing correct config, and mixed content or cleartext fallbacks
in the app.

Fix: decide deliberately. Simplest private posture: DNS-only (grey cloud)
with Caddy terminating TLS on the VPS, HSTS on, TLS 1.2+. If Cloudflare
proxy is used for DDoS cover, use Full (Strict) mode, lock the origin
firewall to Cloudflare ranges, and accept Cloudflare sees traffic metadata
and plaintext at the edge. Either way the app must pin or at least strictly
validate the server certificate and never fall back to HTTP; add a network
security config with cleartext disabled (see L3). Certificate transparency
means the hostname is public; that is fine, it must not be the only defence
(no security by obscurity on admin endpoints; there should be no admin
endpoints).

### M6. Dependency and supply-chain risk (repo, medium)

Direct deps are few and sane: forui, flutter_animate, home_widget,
material_ui, cupertino_icons. Two concerns. First, forui pulls in
google_fonts transitively (pubspec.lock, google_fonts 6.3.3); if any code
path uses it at runtime, the app phones Google for fonts, which contradicts
the no-tracking stance and leaks usage timing. Fonts are bundled locally, so
verify nothing calls GoogleFonts and consider whether forui can be used
without that path, or accept and document it. Second, home_widget and any
future chessground/dartchess, secure storage, and FCM plugins are native-code
dependencies with broad reach; each new plugin is new attack surface and a
new maintainer to trust.

Fix: pin exact versions in pubspec.lock (already committed), review diffs on
upgrade, run `flutter pub outdated` monthly, prefer fewer plugins, and check
each plugin's permissions in the merged manifest after adding it. No
dependency currently shows a known advisory from source inspection alone;
a proper OSV check against the lockfile is worth doing before first release
(it sends package names and versions to OSV, so it needs Umar's go-ahead).

### M7. Abuse and availability on a two-person backend (design, medium)

A public join endpoint, upload presigning, and WebSockets on a small VPS
invite scanning, spam pairing attempts, and resource exhaustion. There is no
WAF team; the Rust service is the wall.

Fix: rate limits on join, presign, and message rates per connection; request
size limits; WebSocket idle timeouts and max message size; fail2ban or
equivalent on SSH; Caddy request body limits; alerting on disk, memory, and
failed-join spikes (even a daily email digest). Backups are also an
availability control: test a restore before the couple depends on it.

### L1. Release builds signed with debug keys (repo, low now, blocker before release)

android/app/build.gradle.kts signs release with the debug config (the Flutter
template TODO). Anyone can produce an APK with the same signature, which
breaks update trust and Play integrity. Fix before any distribution: real
keystore, stored outside the repo (and .gitignore entries for *.jks,
key.properties; currently absent), keystore backed up encrypted off-box,
since losing it means losing the ability to update the installed app.

### L2. Android backup of app data (repo, low)

The main manifest sets no android:allowBackup or data extraction rules, so
defaults apply and app data (future tokens if misplaced, widget prefs, cached
notes and photos) can ride along in cloud/device backups. Fix: set
allowBackup=false or ship data_extraction_rules excluding tokens, widget
data, and caches; tokens belong in Keystore-backed storage which is excluded
from backup by design.

### L3. No network security config yet (repo, low)

No network_security_config.xml, and the release manifest has no INTERNET
permission yet (debug/profile only, correct for now). When networking lands:
add INTERNET to main, cleartextTrafficPermitted=false, and consider
certificate pinning to the VPS hostname with a backup pin, accepting the
rotation hassle. Pinning is optional for a private app; strict TLS is not.

### L4. Demo data and the pairing gate (repo, low)

lib/demo_data.dart holds the fictional Maya/Leo data, clearly placeholder,
no real personal data. Risk is only shipping it: a build that still reads
Demo shows fake data and, worse, the current gate pairs on any tap. Fix:
gate demo data behind a debug flag or delete it when real state lands, and
add a release checklist item. No hardcoded credentials, API keys, or secrets
were found anywhere in the tree or git history; .gitignore covers build
output but should gain .env*, *.jks, key.properties before secrets exist
near the repo.

### L5. Exported components and permissions (repo, informational)

Release manifest is minimal: one exported launcher activity, no permissions,
no deep links, no providers. That is the right baseline. Each future plugin
(FCM, location, widgets, image picker) will add components; review the
merged manifest at each addition, especially exported receivers and any
permission beyond INTERNET, POST_NOTIFICATIONS, and while-using location.

### L6. Logs and crash data (design, informational)

Server logs will naturally contain IPs, timestamps, couple ids, and error
detail; app crash reports could contain note text if breadcrumbs are careless.
Fix: log ids and event types, never content (no note text, answers, location,
tokens, pairing codes); rotate and expire logs; no third-party crash or
analytics SDK, per the privacy stance; if crash reporting is wanted, self-host
or keep it to local, user-shared reports.

## What is already right

No secrets in tree or history. No network code, storage, or tracking SDKs.
Release manifest has zero permissions. Fonts bundled locally. Privacy stance
written down in docs/borrowings.md (no ads, no session replay, no permission
coaching, while-using location). Invite codes expire in 24 hours by design.
Push planned as wake-up only. These are the correct defaults; the findings
above are about keeping them true under implementation pressure.

## Priority order

1. Pairing endpoint rate limiting, hashed single-use codes (H1).
2. Token design: rotation, secure storage, revocation (H2).
3. VPS hardening checklist before first deploy: firewall, SSH keys,
   localhost Postgres, off-box encrypted backups, tested restore (H3).
4. Server-side authorisation and sealed-answer enforcement, with
   cross-couple tests (H4).
5. R2 private bucket, scoped short-lived presigned URLs (M1).
6. Push payloads content-free, FCM key protected (M2).
7. Widget data minimisation and hide-text setting (M3).
8. Release signing, backup rules, network config before first real build
   leaves the house (L1 to L3).

## OSV advisory scan, 2026-12-15

Ran with Umar's approval. All 73 packages in `pubspec.lock` queried against OSV (Pub ecosystem) at their locked versions.

Result: no known advisories affect any locked package. Nothing to upgrade, no reachability questions. Re-run when dependencies change, especially before adding chessground/dartchess and any networking or storage packages for the backend slice. The earlier google_fonts transitive-dependency privacy note stands; that is a behaviour concern, not an advisory.
