#!/usr/bin/env bash
# ==============================================================================
# 0906 Technologies — Stack Health & Smoke Test
# Usage: ./scripts/smoke-test.sh [dev|prod]
# ==============================================================================
set -euo pipefail

MODE="${1:-dev}"

if [[ "${MODE}" == "prod" ]]; then
  if [[ ! -f .env.prod ]]; then
    echo "Error: .env.prod not found." >&2
    exit 1
  fi
  set -a
  # shellcheck disable=SC1091
  source .env.prod
  set +a
  API_URL="${API_URL:-https://api.${DOMAIN}/readyz}"
  FRONTEND_URL="${FRONTEND_URL:-https://${DOMAIN}/api/health}"
else
  API_URL="${API_URL:-http://localhost:8080/readyz}"
  FRONTEND_URL="${FRONTEND_URL:-http://localhost:3000/api/health}"
fi

echo "==> Checking Backend API readiness: ${API_URL}"
curl -fsS --max-time 5 "${API_URL}"
echo ""

echo "==> Checking Frontend health: ${FRONTEND_URL}"
curl -fsS --max-time 5 "${FRONTEND_URL}"
echo ""

echo "Smoke test (${MODE}) passed."
