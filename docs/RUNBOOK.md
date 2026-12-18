# 0906 Technologies — Production Operations Runbook

## 1. Deployment & Automatic Rollback
- Standard deploy: `make prod-deploy` (runs `./scripts/deploy.sh`).
- Flow:
  1. Verifies `.env.prod` contains no `REPLACE_WITH_` placeholders.
  2. Tags currently running `api`, `worker`, and `frontend` image IDs as `:rollback`.
  3. Executes a verified pre-deploy Postgres + MinIO backup (`./scripts/backup.sh --pre-deploy`).
  4. Pulls target images and recreates changed containers.
  5. Waits up to 90s for `api` (`healthy`), `frontend` (`healthy`), and `worker` (`running`, `RestartCount == 0`).
  6. Automatically rolls back to `:rollback` if the health gate fails.
- Manual rollback: `make prod-rollback`.

## 2. Backup & Restore Drill
- Trigger immediate backup: `make backup`.
- Every backup writes `postgres.dump` (verified via `pg_restore --list`), `minio.tar.gz`, and `SHA256SUMS`.
- Restore from backup:
  ```bash
  make restore FILE=backups/<timestamp>
  ```

## 3. Incident Triage
- Live container status & resource usage: `make prod-status`
- Stream logs in browser: `https://logs.<DOMAIN>` (Dozzle, BasicAuth)
- Stream logs via SSH: `make prod-logs`
- External & internal endpoint probes: `make smoke-test ENV=prod`

## 4. Secret Rotation
1. Update the rotated secret (`JWT_SECRET`, `ENCRYPTION_KEY`, `POSTGRES_PASSWORD`, `REDIS_PASSWORD`, `MINIO_ROOT_PASSWORD`, or BasicAuth hashes) in `.env.prod`.
2. Apply changes: `make prod-up`.
3. Verify health: `make smoke-test ENV=prod`.
