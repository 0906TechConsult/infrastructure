#!/bin/sh
# ==============================================================================
# In-container daily backup job (runs inside 0906-prod-backup)
# ==============================================================================
set -eu

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET_DIR="/backups/${STAMP}"
RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-14}"

mkdir -p "${TARGET_DIR}"

pg_dump -Fc > "${TARGET_DIR}/postgres.dump"
pg_restore --list "${TARGET_DIR}/postgres.dump" >/dev/null

tar -czf "${TARGET_DIR}/minio.tar.gz" -C /data/minio .
(cd "${TARGET_DIR}" && sha256sum postgres.dump minio.tar.gz > SHA256SUMS)

find /backups -mindepth 1 -maxdepth 1 -type d -mtime "+${RETENTION_DAYS}" -exec rm -rf {} +
echo "[backup-cron] Verified backup completed: ${TARGET_DIR}"
