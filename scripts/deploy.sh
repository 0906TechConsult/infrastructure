#!/usr/bin/env bash
# ==============================================================================
# 0906 Technologies — Safe Production Deploy with Health Gate & Auto-Rollback
# ==============================================================================
set -euo pipefail

COMPOSE_FILE="compose.prod.yml"
ENV_FILE=".env.prod"
HEALTH_TIMEOUT=90

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "Error: ${ENV_FILE} not found." >&2
  exit 1
fi

if grep -q "REPLACE_WITH_" "${ENV_FILE}"; then
  echo "Error: ${ENV_FILE} still contains REPLACE_WITH_ placeholders. Aborting deploy." >&2
  grep "REPLACE_WITH_" "${ENV_FILE}" | cut -d= -f1 >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a

ORG="${GITHUB_ORG:-0906techconsult}"

# Snapshot currently running image IDs as :rollback so even :latest deploys can roll back cleanly
HAS_ROLLBACK=false
PREV_API_ID="$(docker inspect --format='{{.Image}}' 0906-prod-api 2>/dev/null || true)"
PREV_WORKER_ID="$(docker inspect --format='{{.Image}}' 0906-prod-worker 2>/dev/null || true)"
PREV_FRONTEND_ID="$(docker inspect --format='{{.Image}}' 0906-prod-frontend 2>/dev/null || true)"

if [[ -n "${PREV_API_ID}" && -n "${PREV_WORKER_ID}" && -n "${PREV_FRONTEND_ID}" ]]; then
  docker tag "${PREV_API_ID}" "ghcr.io/${ORG}/backend-api:rollback"
  docker tag "${PREV_WORKER_ID}" "ghcr.io/${ORG}/backend-worker:rollback"
  docker tag "${PREV_FRONTEND_ID}" "ghcr.io/${ORG}/frontend:rollback"
  HAS_ROLLBACK=true
fi

echo "==> [1/4] Running pre-deploy verified backup..."
./scripts/backup.sh --pre-deploy

echo "==> [2/4] Pulling target container images..."
docker compose -f "${COMPOSE_FILE}" --env-file "${ENV_FILE}" pull

echo "==> [3/4] Applying production stack updates..."
docker compose -f "${COMPOSE_FILE}" --env-file "${ENV_FILE}" up -d --remove-orphans

echo "==> [4/4] Waiting up to ${HEALTH_TIMEOUT}s for service healthchecks..."
elapsed=0
api_health="missing"
fe_health="missing"
worker_status="missing"

while (( elapsed < HEALTH_TIMEOUT )); do
  api_health="$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' 0906-prod-api 2>/dev/null || echo "missing")"
  fe_health="$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' 0906-prod-frontend 2>/dev/null || echo "missing")"
  worker_status="$(docker inspect --format='{{.State.Status}}' 0906-prod-worker 2>/dev/null || echo "missing")"
  worker_restarts="$(docker inspect --format='{{.RestartCount}}' 0906-prod-worker 2>/dev/null || echo "99")"

  if [[ "${api_health}" == "healthy" && "${fe_health}" == "healthy" && "${worker_status}" == "running" && "${worker_restarts}" == "0" ]]; then
    echo "Deploy succeeded! api=${api_health}, frontend=${fe_health}, worker=${worker_status}"
    docker image prune -f >/dev/null 2>&1 || true
    exit 0
  fi

  sleep 5
  elapsed=$((elapsed + 5))
done

echo "ERROR: Health gate failed after ${HEALTH_TIMEOUT}s (api=${api_health}, frontend=${fe_health}, worker=${worker_status})." >&2
if [[ "${HAS_ROLLBACK}" == "true" ]]; then
  echo "Attempting automatic rollback to :rollback snapshot..." >&2
  IMAGE_TAG="rollback" docker compose -f "${COMPOSE_FILE}" --env-file "${ENV_FILE}" up -d --remove-orphans
fi
exit 1
