#!/usr/bin/env bash
# Nightly encrypted off-box backup (audit H3). Dumps Postgres from the
# compose db service, encrypts with age to a public key whose private half
# lives OFF the VPS, uploads to a private R2 bucket with a write-only-ish
# token, prunes local copies. Configure via /etc/birdhouse/backup.env
# (0600): AGE_RECIPIENT, R2_ENDPOINT, R2_BUCKET, AWS_ACCESS_KEY_ID,
# AWS_SECRET_ACCESS_KEY (R2 S3-compatible credentials, separate token
# from any media token, scoped to the backup bucket only).
set -euo pipefail
set -a; source /etc/birdhouse/backup.env; set +a

cd /opt/birdhouse/server
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
file="birdhouse-${stamp}.sql.gz.age"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

docker compose exec -T db pg_dump -U birdhouse birdhouse \
  | gzip \
  | age -r "$AGE_RECIPIENT" -o "$tmp/$file"

aws --endpoint-url "$R2_ENDPOINT" s3 cp "$tmp/$file" "s3://$R2_BUCKET/$file"
echo "backup uploaded: $file"
# Retention is enforced by an R2 lifecycle rule on the bucket (30 days),
# not here, so a compromised box cannot delete old backups.
