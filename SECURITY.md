# Security Policy

## Threat model

Self-hosted, two users, one couple. No ads, no analytics, no third-party SDK
that sees content. Secrets, credentials and connection strings are never
committed; every secret lives in an untracked `.env` or a host-level mount.
The realistic attacker is someone who reaches the public API endpoint, so the
controls that matter are auth, per-couple scoping on every query, rate limits
and the size caps.

## Reporting a vulnerability

Open a private GitHub security advisory on this repository. That reaches only
the maintainer and keeps the report off the public issue tracker.

If you cannot use advisories, email the address in the git commit log.

The controls this describes are in the code: auth and session handling in
`server/src/security.rs`, per-couple scoping in `server/src/lib.rs`, sealed
game state in `server/src/sealed_games.rs`.

## Out of scope

- Compromise of the host the service runs on. The box is single-tenant and
  the operator is the only user.
- Issues in the bundled Fontshare fonts or in Flutter, axum, sqlx or Postgres
  themselves. Report those upstream.
- Anything that needs physical access to one of the two phones.
