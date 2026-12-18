# Birdhouse — Design System

<!-- Recorded at finish of the Home build, 2026-12-15, from the built world. -->

## World

**Pinned by the user** (2026-12-14, beats any roll): *"Black and white interface. Colour comes from the couple: their photos, doodles and two personal accents. No cream."* Authority: `docs/product-spec.md` §17 and `.impeccable/reference/pinned-design-language.png`.

The interface is monochrome. The relationship supplies all the colour: the two partner accents appear only on things a partner *did* — notes, answers, doodles, presence. Chrome (surfaces, buttons, navigation) never takes an accent.

## Tokens

### Neutral ramp (no cream)

`#FFFFFF · #F6F6F7 · #EDEDEF · #DEDEE2 · #C4C4CA · #9A9AA3 · #6E6E77 · #515159 · #38383F · #232327 · #161619 · #0C0C0E` (steps 0–950)

### Accents

| Accent | Role | Light | Dark |
|---|---|---|---|
| Cobalt | Partner A | `#2F55F5` | `#7D97FF` |
| Tangerine | Partner B | `#FF6A2B` | `#FF8A55` |
| Citron | **Streak only** | `#F2DC1D` | `#F7E54A` |
| Green | Online, done | `#14995A` | `#3FCB87` |
| Red | Delete, errors | `#D92D43` | `#FF6B7D` |

Text-on-accent rules: white text on cobalt; dark-900 text on tangerine and citron; in dark mode, 950 text on lightened accents. Accent **text** uses the Deep ramp in light mode (`#1B37B0` cobalt, `#A83A08` tangerine). Never rely on colour alone: partner artifacts also carry the partner's name or photo.

### Theme roles

Background 0/950 · Card 50/900 · Divider 100/800 · Main text 900/50 · Secondary text 500/400 · Main button 900-fill/0-text ↔ 50-fill/950-text (light/dark). The primary button inverts between modes, full radius, and is the strongest element on any screen.

## Typography

- **Cabinet Grotesk** (Fontshare, ITF FFL — `assets/licenses/`): the display voice. Counter 56/60/800 · Title 28/34/700 · Question 22/28/700.
- **Switzer** (Fontshare, ITF FFL): the UI voice. Body 16/24/400 · Button 16/20/600 · Label 13/18/500 · Tab 12/16/500.

Bundled weights: Cabinet 700/800, Switzer 400/500/600 (`assets/fonts/`). sp units throughout; font-scale 1.3 verified without clipping.

## Shape, spacing, surfaces

Spacing steps 4/8/12/16/24/32/48 · screen side margin 24 · cards radius 20 · inputs 12 · buttons full · touch targets ≥48. Surfaces separate by **shade, never shadow**; no gradients, bevels, or faked physicality. Dark mode is a first-class scheme.

## Signature moves

1. **The days card** — days together in Cabinet 52/54/800 with "days together · since …" beneath, and the citron streak pill beside it: the one place citron appears on Home. In December the pill turns ice blue (#CFE9FF / #0B4A6E) under the seasonal look, and citron comes back in January.
2. **People are their colour** — every partner artifact carries its author's initial avatar in that partner's accent (cobalt you, tangerine your partner) next to the name, so colour is never the only signal.
3. **The inverting primary button** — black pill on white, white pill on black. Game boards use the same pill (`GameButton` in `lib/games/game_shell.dart`), muted with grey text while disabled.
4. **The bottom bar** — Home / Draw / Games / Plans / Profile, active tab in main-text colour, never an accent. The Games tab holds the quiz packs and the arcade boards.

## Stack

Flutter 3.50 (Android). **Forui** component base (FScaffold, FBottomNavigationBar, FButton) themed via custom `FColors` from this ramp; **home_widget** for home-screen widgets (the Glance Kotlin side is in `android/app/src/main/kotlin/.../widgets/`); tokens in `lib/theme.dart` (`Nest`), display formatting in `lib/format.dart`, the couple's own values in `lib/session.dart`. Game boards share their chrome through `lib/games/game_shell.dart`.

## Provenance

Visual world pinned by the user 2026-12-14 (`docs/product-spec.md` §17 and the board at `.impeccable/reference/pinned-design-language.png`). Home layout is the approved design of 2026-12-15 (wordmark and avatars, days and streak card, Daily Spark, partner note and doodle, next plan, game strip).
