#!/usr/bin/env bash
# ==============================================================================
# 0906 Technologies — Verified Production Backup (Postgres + MinIO)
# ==============================================================================
set -euo pipefail

ENV_FILE=".env.prod"
if [[ -f "${ENV_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
  set +a
fi

BACKUP_ROOT="${BACKUP_DIR:-./backups}"
RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-14}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET_DIR="${BACKUP_ROOT}/${STAMP}"

mkdir -p "${TARGET_DIR}"

if ! docker ps --format '{{.Names}}' | grep -q '^0906-prod-postgres$'; then
  echo "Warning: 0906-prod-postgres is not running; skipping backup."
  exit 0
fi

echo "==> Backing up PostgreSQL (${POSTGRES_DB:-techconsult})..."
docker exec -e PGPASSWORD="${POSTGRES_PASSWORD}" 0906-prod-postgres \
  pg_dump -U "${POSTGRES_USER:-techconsult}" -d "${POSTGRES_DB:-techconsult}" -Fc \
  > "${TARGET_DIR}/postgres.dump"

echo "==> Verifying PostgreSQL dump integrity..."
docker exec -i 0906-prod-postgres pg_restore --list < "${TARGET_DIR}/postgres.dump" >/dev/null

MINIO_VOLUME="${COMPOSE_PROJECT_NAME:-0906tech-prod}_miniodata_prod"

echo "==> Backing up MinIO object storage volume (${MINIO_VOLUME})..."
docker run --rm \
  -v "${MINIO_VOLUME}:/data:ro" \
  -v "$(cd "${TARGET_DIR}" && pwd)":/backup \
  alpine:3.21 tar -czf /backup/minio.tar.gz -C /data .

echo "==> Generating SHA-256 manifest..."
(cd "${TARGET_DIR}" && sha256sum postgres.dump minio.tar.gz > SHA256SUMS)

echo "==> Pruning backups older than ${RETENTION_DAYS} days..."
find "${BACKUP_ROOT}" -mindepth 1 -maxdepth 1 -type d -mtime "+${RETENTION_DAYS}" -exec rm -rf {} +

echo "Verified backup complete: ${TARGET_DIR}"
