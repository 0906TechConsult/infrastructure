#!/usr/bin/env bash
# ==============================================================================
# 0906 Technologies — Verified Production Restore
# Usage: ./scripts/restore.sh backups/<timestamp>
# ==============================================================================
set -euo pipefail

BACKUP_PATH="${1:-}"
ENV_FILE=".env.prod"

if [[ -z "${BACKUP_PATH}" || ! -d "${BACKUP_PATH}" ]]; then
  echo "Usage: $0 <backup-directory>" >&2
  exit 1
fi

if [[ -f "${ENV_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
  set +a
fi

echo "==> Verifying SHA-256 checksums in ${BACKUP_PATH}..."
(cd "${BACKUP_PATH}" && sha256sum -c SHA256SUMS)

read -r -p "Restore PRODUCTION Postgres & MinIO from ${BACKUP_PATH}? This overwrites current data! [y/N] " ans
if [[ "${ans}" != "y" && "${ans}" != "Y" ]]; then
  echo "Aborted."
  exit 0
fi

echo "==> Stopping api and worker during restore..."
docker compose -f compose.prod.yml --env-file "${ENV_FILE}" stop api worker

echo "==> Restoring PostgreSQL..."
docker exec -i -e PGPASSWORD="${POSTGRES_PASSWORD}" 0906-prod-postgres \
  pg_restore -U "${POSTGRES_USER:-techconsult}" -d "${POSTGRES_DB:-techconsult}" \
  --clean --if-exists --no-owner --no-privileges < "${BACKUP_PATH}/postgres.dump"

MINIO_VOLUME="${COMPOSE_PROJECT_NAME:-0906tech-prod}_miniodata_prod"

echo "==> Restoring MinIO data volume (${MINIO_VOLUME})..."
docker run --rm \
  -v "${MINIO_VOLUME}:/data" \
  -v "$(cd "${BACKUP_PATH}" && pwd)":/backup:ro \
  alpine:3.21 sh -c "rm -rf /data/* && tar -xzf /backup/minio.tar.gz -C /data"

echo "==> Restarting api and worker..."
docker compose -f compose.prod.yml --env-file "${ENV_FILE}" start api worker

echo "Restore completed successfully."
