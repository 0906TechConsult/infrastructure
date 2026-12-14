#!/usr/bin/env bash
# ==============================================================================
# 0906 Technologies — Cryptographic Secret Generator for .env.prod
# ==============================================================================
set -euo pipefail

ENV_FILE="${1:-.env.prod}"

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "Error: ${ENV_FILE} not found. Run 'make init-env' first." >&2
  exit 1
fi

command -v openssl >/dev/null 2>&1 || { echo "Error: openssl is required." >&2; exit 1; }

gen_hex() { openssl rand -hex "$1"; }
gen_b64() { openssl rand -base64 "$1" | tr -d '=+/\n' | head -c "$2"; }

replace_line() {
  local key="$1"
  local val="$2"
  local tmp
  tmp="$(mktemp)"
  awk -v k="${key}" -v v="${val}" '
    BEGIN { FS="="; OFS="=" }
    $1 == k { print k, v; next }
    { print }
  ' "${ENV_FILE}" > "${tmp}"
  mv "${tmp}" "${ENV_FILE}"
}

replace_if_placeholder() {
  local key="$1"
  local placeholder="$2"
  local val="$3"
  if grep -q "^${key}=${placeholder}$" "${ENV_FILE}"; then
    replace_line "${key}" "${val}"
    echo "Generated ${key}"
  fi
}

PG_PASS="$(gen_b64 32 28)"
RD_PASS="$(gen_b64 32 28)"
MN_PASS="$(gen_b64 32 28)"
JWT_SEC="$(gen_b64 48 48)"
ENC_KEY="$(gen_hex 32)"
ADM_PASS="$(gen_b64 24 20)"
OPS_PASS="$(gen_b64 24 20)"

replace_if_placeholder "POSTGRES_PASSWORD" "REPLACE_WITH_STRONG_POSTGRES_PASSWORD" "${PG_PASS}"
replace_if_placeholder "REDIS_PASSWORD" "REPLACE_WITH_STRONG_REDIS_PASSWORD" "${RD_PASS}"
replace_if_placeholder "MINIO_ROOT_PASSWORD" "REPLACE_WITH_STRONG_MINIO_PASSWORD" "${MN_PASS}"
replace_if_placeholder "S3_SECRET_KEY" "REPLACE_WITH_STRONG_MINIO_PASSWORD" "${MN_PASS}"
replace_if_placeholder "JWT_SECRET" "REPLACE_WITH_AT_LEAST_32_CHAR_RANDOM_SECRET" "${JWT_SEC}"
replace_if_placeholder "ENCRYPTION_KEY" "REPLACE_WITH_64_CHAR_HEX_KEY" "${ENC_KEY}"
replace_if_placeholder "BOOTSTRAP_ADMIN_PASSWORD" "REPLACE_WITH_STRONG_ADMIN_PASSWORD" "${ADM_PASS}"

if grep -q "REPLACE_WITH_BCRYPT_HASH" "${ENV_FILE}"; then
  if command -v htpasswd >/dev/null 2>&1; then
    OPS_HASH="$(htpasswd -nbB admin "${OPS_PASS}")"
  else
    OPS_HASH="$(docker run --rm httpd:2.4-alpine htpasswd -nbB admin "${OPS_PASS}")"
  fi
  replace_line "TRAEFIK_DASHBOARD_USERS" "'${OPS_HASH}'"
  replace_line "OPS_BASIC_AUTH_USERS" "'${OPS_HASH}'"
  echo "Generated TRAEFIK_DASHBOARD_USERS & OPS_BASIC_AUTH_USERS"
  echo "Ops BasicAuth credentials -> user: admin | password: ${OPS_PASS} (save this now!)"
fi

if grep -q "^DATABASE_URL=.*REPLACE_WITH_STRONG_POSTGRES_PASSWORD" "${ENV_FILE}"; then
  PG_NOW="$(grep '^POSTGRES_PASSWORD=' "${ENV_FILE}" | cut -d= -f2-)"
  PG_USER="$(grep '^POSTGRES_USER=' "${ENV_FILE}" | cut -d= -f2-)"
  PG_DB="$(grep '^POSTGRES_DB=' "${ENV_FILE}" | cut -d= -f2-)"
  replace_line "DATABASE_URL" "postgres://${PG_USER}:${PG_NOW}@postgres:5432/${PG_DB}?sslmode=disable"
  echo "Updated DATABASE_URL"
fi

echo "Done. Review ${ENV_FILE} (set DOMAIN, ACME_EMAIL, and SMTP_PASSWORD before deploying)."
