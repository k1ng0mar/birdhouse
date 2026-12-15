# Borrowings from Lovio and Love8

Decided by Umar, 2026-12-15, from the REA investigation of Lovio
(com.fourplex.lovio) and Love8 (ltd.love8.couples.relationship).
Report and video contact sheets live in the design workspace
(`couples-app-design/rea/`). Our design direction wins wherever these
conflict with it.

## Copy (proven mechanics)

- Hidden answers until both partners finish, everywhere: Daily Spark,
  quizzes, games.
- In-sync percentage plus per-question breakdown after a quiz
  (slider per question, both partners' dots on it).
- "Waiting for <partner>" states on widgets and streaks.
- Seen presence and note bubbles over the avatars on Home.
- Daily Spark countdown to the next question.
- Invite-code pairing with 24h expiry, no account wall before pairing.
- Per-widget configure screens.
- Seasonal advent calendar.

## Adapt (good idea, our version)

- Shared pet becomes the bird in the birdhouse: fed by streaks and
  answers, lives on the widget.
- Location sharing: while-using only, mutual, clear off switch.
  Never background tracking, never permission coaching.
- Quiz depth: fewer, better packs instead of a locked warehouse.
- Home sections without the endless banner feed. One screen.

## Skip (where they lose trust)

- Session replay and analytics SDKs watching private notes.
- Silent account creation, demographic profiling onboarding.
- Permission coaching.
- Ads, unlock banners in Home, paywall sheets over navigation.
- Bloat: duplicate SDKs, dozens of widget providers, test
  environments in production.

## Build order note

After the core loop, first three: waiting states, in-sync results,
the bird.

## Offline Games additions (Umar, 2026-12-15)
Live games are in scope. Backend on Umar's US VPS, no network shyness. Add: Number Connect as competitive merge race, Hangman with partner-set word, Table Tennis live, Darts 301, Word Connect co-op crossword, Dots and Boxes back on a bigger board. Block Bloom follows the Color Blocks drag-and-clear mechanic.
