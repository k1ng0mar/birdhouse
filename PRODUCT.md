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

Two Android phones (his: a mid-range phone / Android). Daily-use rituals: morning/evening check-ins, home-screen widgets, streaks. Backend choice is an open decision (Supabase-style backend like Lovio's clean model is the reference; self-hosted or managed TBD).

## Capabilities and Constraints

- Flutter (3.50.2 stable), Android only. Not a public project; no Play Store release planned, sideloaded to both phones. (The spec's iPhone mentions are Lovio-modelling; Android-only stands.)
- **Full feature and rule spec: `docs/product-spec.md`** (user-authored, pinned). Navigation: Home / Draw / Talk / Plans / Profile. Pair once, everything syncs, everything unlocked for both.
- No ads, no third-party trackers/analytics/session replay. Crash reporting, if any, must be self-hosted or off.
- Permissions: minimum viable (notifications optional; location only if the distance feature ships, foreground-only, only latest position kept).
- Undecided: backend (Supabase with RLS recommended — sync, notes, widgets all need it), accounts (spec marks sign-in ✱; device-bound pairing recommended for personal use), iOS (later, maybe).
- UI stack (user-pinned 2026-12-14): **Forui** component base (shadcn-style, fully themed to the pinned monochrome system), **flutter_animate** for motion, **home_widget** for home-screen widgets (native Kotlin/XML side built later), **perfect_freehand** for the Draw canvas (later milestone); Rive/Lottie/flutter_confetti shortlisted for celebrations (day 100/365).
- Build order per spec §16: pairing+Home → canvas/notes → spark/streak → days/memories → quizzes → plans → widgets/studio → arcade → seasonal.

## Brand Commitments

Name: Birdhouse (confirmed). The partners' in-app identities: Bird & Yo. Display name "Birdhouse", package `birdhouse`, org `app.birdhouse`.

**Pinned visual world (user-pinned 2026-12-14, beats any roll):** "Black and white interface. Colour comes from the couple: their photos, doodles and two personal accents. No cream." Neutral ramp #FFFFFF→#0C0C0E; Cobalt #2F55F5 = partner A, Tangerine #FF6A2B = partner B, Citron #F2DC1D = streak only, green/red = status semantics; Cabinet Grotesk (display) + Switzer (UI) from Fontshare; full rules in docs/product-spec.md §17 and .impeccable/reference/pinned-design-language.png.

## Evidence on Hand

Lovio/Love8 teardown report and artifacts (`~ubuntu/rea-investigation/`): feature inventories (17 quiz packs, 8 arcade games, widget roster), UX anti-patterns to avoid (permission priming, pairing walls, silent accounts), and the clean-model reference (Lovio: single backend, no ads). User-made screen recording of Lovio UI. No logos, fonts, or other brand assets yet — must not fabricate heritage claims.

## Product Principles

1. Privacy is architecture, not policy: no third-party SDK that phones home.
2. Only what the two of them use daily ships; nothing for "engagement".
3. Permissions are asked in context, never coached (the Love8 anti-pattern).
4. Craft bar of a shipped product, audience of two.
5. Android-first; every choice must run well on a mid-range Android phone.
