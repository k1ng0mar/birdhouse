#!/usr/bin/env bash
# Local smoke harness: runs the debug server on 127.0.0.1:8092 against a
# throwaway Postgres (docker container birdhouse-devdb on 55432), creates
# two paired users, and leaves their access tokens in dev/.tokens.
# Never points at the live database.
set -euo pipefail
cd "$(dirname "$0")/.."
export DATABASE_URL=postgres://dev:dev@127.0.0.1:55432/dev
export BIND_ADDR=127.0.0.1:8092
BASE=http://127.0.0.1:8092

if [[ "${1:-}" == "reset" ]]; then
  docker exec birdhouse-devdb psql -U dev -d dev -qc "DROP SCHEMA public CASCADE; CREATE SCHEMA public;"
fi

pkill -f "target/debug/birdhouse-server" 2>/dev/null || true
cargo build -q
nohup ./target/debug/birdhouse-server > dev/server.log 2>&1 &
for _ in $(seq 1 50); do curl -fsS "$BASE/health" >/dev/null 2>&1 && break; sleep 0.2; done

tok() { python3 -c 'import json,sys; print(json.load(sys.stdin)["tokens"]["access_token"])'; }
suffix=$RANDOM
A=$(curl -fsS "$BASE/v1/auth/register" -H 'content-type: application/json' \
  -d "{\"username\":\"alice$suffix\",\"password\":\"correct horse battery\",\"timezone\":\"Africa/Lagos\"}" | tok)
B=$(curl -fsS "$BASE/v1/auth/register" -H 'content-type: application/json' \
  -d "{\"username\":\"bob$suffix\",\"password\":\"correct horse battery\",\"timezone\":\"Europe/London\"}" | tok)
CODE=$(curl -fsS -X POST "$BASE/v1/pairing/create" -H "authorization: Bearer $A" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["code"])')
curl -fsS "$BASE/v1/pairing/join" -H "authorization: Bearer $B" -H 'content-type: application/json' \
  -d "{\"code\":\"$CODE\"}" >/dev/null
printf 'A=%s\nB=%s\nBASE=%s\n' "$A" "$B" "$BASE" > dev/.tokens
echo "paired alice$suffix + bob$suffix; tokens in dev/.tokens"
