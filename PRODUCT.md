# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

The developer and his partner ("Bird" and "Yo" in their Lovio accounts) — one couple, in a long-distance relationship, using it on their own Android phones. No other audience. Built personally, but with the craft bar of a shipped product.

## Product Purpose

Birdhouse is a private shared space for the two of them: pairing by invite code, a Daily Spark question, quizzes and two-player games, shared widgets (days together, distance, notes), and shared memories. Success = the two actually use it daily; it earns its place on both home screens.

## Positioning

Privacy-first by construction, as a direct answer to what the Lovio/Love8 teardown showed: no ads, no trackers, no analytics SDKs, no profiling onboarding, minimal permissions, no silent account creation — pairing is the only identity. A neighboring couples app cannot truthfully copy "nothing leaves the two phones except what the partner sees."

## Operating Context

Two Android phones (his: a mid-range phone / Android). Daily-use rituals: morning/evening check-ins, home-screen widgets, streaks. Backend: the self-hosted Rust service in `server/` (axum + Postgres, one VPS behind Caddy; deploy with `docker compose`).

## Capabilities and Constraints

- Flutter (3.50.2 stable), Android only. Not a public project; no Play Store release planned, sideloaded to both phones. (The spec's iPhone mentions are Lovio-modelling; Android-only stands.)
- **Full feature and rule spec: `docs/product-spec.md`** (user-authored, pinned). Navigation: Home / Draw / Games / Plans / Profile (Games holds the quiz packs and the twenty boards). Pair once, everything syncs, everything unlocked for both.
- No ads, no third-party trackers/analytics/session replay. Crash reporting, if any, must be self-hosted or off. The one third-party service is Firebase Cloud Messaging for wake-ups, and its payloads carry only a type and an opaque id; notification text is composed on the phone.
- Permissions: minimum viable (notifications optional; location only if the distance feature ships, foreground-only, only latest position kept).
- Accounts: username + password with a one-time recovery code; no email, phone number or third-party sign-in. Pairing by single-use invite code joins the two accounts into one house.
- Undecided: iOS (builds, untested).
- UI stack: **Forui** component base (shadcn-style, themed to the pinned monochrome system) and **home_widget** for the ten Glance home-screen widgets. Motion uses Flutter's own animation APIs; no animation package is installed.
- Shipped from spec §16: date-idea swiping (migration 0008) and seasonal content (migration 0009). Two-phone play ships on all twenty boards: sixteen through the turn endpoints, Charades, Sling Puck and Table Tennis over the socket relay, and Maze Chase server-refereed. Languages are dropped: both users speak English.

## Brand Commitments

Name: Birdhouse (confirmed). The partners' in-app identities: Bird & Yo. Display name "Birdhouse", Dart package `birdhouse`, application id `com.thatonebird.birdhouse` (matches the Firebase Android app; a build of `app.birdhouse.birdhouse` fails `processDebugGoogleServices`).

**Pinned visual world (user-pinned 2026-12-14, beats any roll):** "Black and white interface. Colour comes from the couple: their photos, doodles and two personal accents. No cream." Neutral ramp #FFFFFF→#0C0C0E; Cobalt #2F55F5 = partner A, Tangerine #FF6A2B = partner B, Citron #F2DC1D = streak only, green/red = status semantics; Cabinet Grotesk (display) + Switzer (UI) from Fontshare; full rules in docs/product-spec.md §17 and .impeccable/reference/pinned-design-language.png.

## Evidence on Hand

Lovio/Love8 teardown report and artifacts (`~ubuntu/rea-investigation/`): feature inventories (17 quiz packs, 8 arcade games, widget roster), UX anti-patterns to avoid (permission priming, pairing walls, silent accounts), and the clean-model reference (Lovio: single backend, no ads). User-made screen recording of Lovio UI. No logos, fonts, or other brand assets yet — must not fabricate heritage claims.

## Product Principles

1. Privacy is architecture, not policy: no third-party SDK that phones home with content (FCM wake-ups carry type + opaque id only).
2. Only what the two of them use daily ships; nothing for "engagement".
3. Permissions are asked in context, never coached (the Love8 anti-pattern).
4. Craft bar of a shipped product, audience of two.
5. Android-first; every choice must run well on a mid-range Android phone.
