# ==============================================================================
# 0906 Technologies — Enterprise Infrastructure Makefile
# ==============================================================================
SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help
.SHELLFLAGS := -eu -o pipefail -c

DEV_COMPOSE  := docker compose -f compose.dev.yml --env-file .env.dev
PROD_COMPOSE := docker compose -f compose.prod.yml --env-file .env.prod
IMAGE_TAG    ?= latest
SERVICE      ?=

# Colors (disabled automatically when not a TTY)
ifneq (,$(findstring xterm,$(TERM)))
	BLUE   := \033[1;34m
	GREEN  := \033[1;32m
	YELLOW := \033[1;33m
	CYAN   := \033[1;36m
	RESET  := \033[0m
else
	BLUE   :=
	GREEN  :=
	YELLOW :=
	CYAN   :=
	RESET  :=
endif

.PHONY: help init-env generate-secrets doctor \
	dev dev-d dev-deps dev-tools dev-down dev-restart dev-logs dev-ps dev-clean \
	dev-test-backend dev-test-frontend test-all \
	prod-preflight prod-pull prod-up prod-build prod-build-push prod-deploy \
	prod-restart prod-rollback prod-down prod-logs prod-ps prod-status prod-prune \
	migrate-up migrate-down db-shell redis-cli prod-db-shell prod-redis-cli backup restore \
	validate security-scan smoke-test

# ------------------------------------------------------------------------------
# Help (Self-Documenting)
# ------------------------------------------------------------------------------
help: ## Show all available infrastructure commands
	@printf "$(BLUE)0906 Technologies — Enterprise Infrastructure$(RESET)\n\n"
	@awk 'BEGIN {FS = ":.*##"; section="General"} \
		/^# --- / { section=$$0; gsub(/^# --- | ---$$/, "", section); printf "\n$(CYAN)%s:$(RESET)\n", section } \
		/^[a-zA-Z0-9_-]+:.*?## / { printf "  $(GREEN)%-22s$(RESET) %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo ""

# ------------------------------------------------------------------------------
# Preflight Guards
# ------------------------------------------------------------------------------
.require-docker:
	@command -v docker >/dev/null 2>&1 || { echo "Error: docker is not installed."; exit 1; }
	@docker compose version >/dev/null 2>&1 || { echo "Error: docker compose v2 is required."; exit 1; }

.require-env-dev:
	@test -f .env.dev || { echo "Error: .env.dev not found. Run 'make init-env' first."; exit 1; }

.require-env-prod:
	@test -f .env.prod || { echo "Error: .env.prod not found. Run 'make init-env' first."; exit 1; }

.check-prod-secrets: .require-env-prod
	@if grep -q "REPLACE_WITH_" .env.prod; then \
		echo "Error: .env.prod still contains REPLACE_WITH_ placeholders:"; \
		grep "REPLACE_WITH_" .env.prod | cut -d= -f1; \
		echo "Run 'make generate-secrets' and fill remaining placeholders (e.g. SMTP_PASSWORD)."; \
		exit 1; \
	fi

# --- Bootstrap & Secrets ---
init-env: ## Initialize .env.dev and .env.prod from example templates
	@if [ ! -f .env.dev ]; then cp .env.dev.example .env.dev && echo "Created .env.dev"; else echo ".env.dev already exists (skipped)"; fi
	@if [ ! -f .env.prod ]; then cp .env.prod.example .env.prod && echo "Created .env.prod"; else echo ".env.prod already exists (skipped)"; fi

generate-secrets: .require-env-prod ## Generate cryptographically strong secrets into .env.prod
	./scripts/generate-secrets.sh .env.prod

doctor: ## Run host, repository, and environment diagnostics
	@echo "=== 0906 Infrastructure Doctor ==="
	@command -v docker >/dev/null 2>&1 && docker --version || echo "[WARN] docker not found"
	@docker compose version 2>/dev/null || echo "[WARN] docker compose v2 not found"
	@command -v openssl >/dev/null 2>&1 && openssl version || echo "[WARN] openssl not found"
	@command -v shellcheck >/dev/null 2>&1 && echo "[OK] shellcheck installed" || echo "[INFO] shellcheck not installed (optional)"
	@test -d ../backend && echo "[OK] ../backend repository present" || echo "[FAIL] ../backend missing"
	@test -d ../frontend && echo "[OK] ../frontend repository present" || echo "[FAIL] ../frontend missing"
	@test -f .env.dev && echo "[OK] .env.dev present" || echo "[WARN] .env.dev missing (run make init-env)"
	@test -f .env.prod && echo "[OK] .env.prod present" || echo "[INFO] .env.prod not created yet"
	@df -h . | tail -n 1

# --- Local Development ---
dev: .require-docker .require-env-dev ## Start full local dev stack (foreground with hot-reload)
	$(DEV_COMPOSE) up --build

dev-d: .require-docker .require-env-dev ## Start full local dev stack in background
	$(DEV_COMPOSE) up --build -d

dev-deps: .require-docker .require-env-dev ## Start only backing services (Postgres, Redis, MinIO, Mailpit)
	$(DEV_COMPOSE) up -d postgres redis minio minio-init mailpit

dev-tools: .require-docker .require-env-dev ## Start local dev stack + Adminer DB UI (http://localhost:8081)
	$(DEV_COMPOSE) --profile tools up --build -d

dev-test-backend: ## Run Go backend test suite with race detector
	$(MAKE) -C ../backend test-race

dev-test-frontend: ## Run frontend TypeScript check and ESLint
	$(MAKE) -C ../frontend typecheck lint

test-all: validate dev-test-backend dev-test-frontend ## Run infra validation + backend tests + frontend checks
	@echo "All infrastructure, backend, and frontend checks passed."

dev-down: .require-docker .require-env-dev ## Stop local dev stack
	$(DEV_COMPOSE) down

dev-restart: .require-docker .require-env-dev ## Restart local dev stack (or SERVICE=<name>)
	$(DEV_COMPOSE) restart $(SERVICE)

dev-logs: .require-docker .require-env-dev ## Follow local dev logs (or SERVICE=<name>)
	$(DEV_COMPOSE) logs -f --tail=200 $(SERVICE)

dev-ps: .require-docker .require-env-dev ## Show local dev container status
	$(DEV_COMPOSE) ps

dev-clean: .require-docker .require-env-dev ## Remove local dev containers and volumes (destructive)
	@read -r -p "This will delete all local dev DB/Redis/MinIO volumes. Continue? [y/N] " ans; \
	if [ "$$ans" = "y" ] || [ "$$ans" = "Y" ]; then \
		$(DEV_COMPOSE) down -v --remove-orphans; \
	else \
		echo "Aborted."; \
	fi

# --- Production Operations ---
prod-preflight: doctor validate .check-prod-secrets ## Run pre-deployment checks (host, configs, prod secrets)
	@echo "Production preflight checks passed."

prod-pull: .require-docker .require-env-prod ## Pull production GHCR images (override with IMAGE_TAG=...)
	IMAGE_TAG=$(IMAGE_TAG) $(PROD_COMPOSE) pull

prod-up: .require-docker .check-prod-secrets ## Start production stack using registry images
	IMAGE_TAG=$(IMAGE_TAG) $(PROD_COMPOSE) up -d --remove-orphans

prod-build: .require-docker .check-prod-secrets ## Build and start production stack from local sibling repos
	IMAGE_TAG=$(IMAGE_TAG) $(PROD_COMPOSE) up -d --build --remove-orphans

prod-build-push: .require-docker .check-prod-secrets ## Build & push api, worker, frontend images to GHCR (IMAGE_TAG=...)
	IMAGE_TAG=$(IMAGE_TAG) $(PROD_COMPOSE) build api worker frontend
	IMAGE_TAG=$(IMAGE_TAG) $(PROD_COMPOSE) push api worker frontend

prod-deploy: .require-docker .check-prod-secrets ## Safe production deploy (pre-backup + pull + health gate + auto-rollback)
	IMAGE_TAG=$(IMAGE_TAG) ./scripts/deploy.sh

prod-restart: .require-docker .check-prod-secrets ## Restart production stack (or SERVICE=<name>)
	$(PROD_COMPOSE) restart $(SERVICE)

prod-rollback: .require-docker .check-prod-secrets ## Roll back production app services to :rollback snapshot
	@read -r -p "Roll back PRODUCTION api, worker, and frontend to :rollback? [y/N] " ans; \
	if [ "$$ans" = "y" ] || [ "$$ans" = "Y" ]; then \
		IMAGE_TAG=rollback $(PROD_COMPOSE) up -d --remove-orphans; \
	else \
		echo "Aborted."; \
	fi

prod-down: .require-docker .require-env-prod ## Stop production stack (with confirmation)
	@read -r -p "Stop PRODUCTION stack? [y/N] " ans; \
	if [ "$$ans" = "y" ] || [ "$$ans" = "Y" ]; then \
		$(PROD_COMPOSE) down; \
	else \
		echo "Aborted."; \
	fi

prod-logs: .require-docker .require-env-prod ## Follow production logs (or SERVICE=<name>)
	$(PROD_COMPOSE) logs -f --tail=200 $(SERVICE)

prod-ps: .require-docker .require-env-prod ## Show production container status
	$(PROD_COMPOSE) ps

prod-status: .require-docker .require-env-prod ## Show production container status and live CPU/RAM usage
	$(PROD_COMPOSE) ps
	@echo ""
	@docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.PIDs}}" $$(docker ps -q --filter "name=0906-prod-") 2>/dev/null || true

prod-prune: .require-docker ## Safely prune dangling Docker images older than 7 days (keeps volumes)
	docker image prune -af --filter "until=168h"

# --- Database, Storage & Backups ---
migrate-up: .require-docker .require-env-dev ## Run backend DB migrations up (dev stack)
	$(DEV_COMPOSE) exec api go run ./cmd/migrate -direction=up

migrate-down: .require-docker .require-env-dev ## Rollback backend DB migrations (dev stack)
	$(DEV_COMPOSE) exec api go run ./cmd/migrate -direction=down

db-shell: .require-docker .require-env-dev ## Open psql shell in dev Postgres
	$(DEV_COMPOSE) exec postgres psql -U postgres -d techconsult

redis-cli: .require-docker .require-env-dev ## Open redis-cli in dev Redis
	$(DEV_COMPOSE) exec redis redis-cli

prod-db-shell: .require-docker .require-env-prod ## Open psql shell in production Postgres
	@set -a && source .env.prod && set +a && \
	$(PROD_COMPOSE) exec postgres psql -U "$${POSTGRES_USER}" -d "$${POSTGRES_DB}"

prod-redis-cli: .require-docker .require-env-prod ## Open authenticated redis-cli in production Redis
	@set -a && source .env.prod && set +a && \
	$(PROD_COMPOSE) exec redis redis-cli -a "$${REDIS_PASSWORD}"

backup: .require-docker .require-env-prod ## Run immediate verified production Postgres & MinIO backup
	./scripts/backup.sh

restore: .require-docker .require-env-prod ## Restore production backup (usage: make restore FILE=backups/...)
	@test -n "$(FILE)" || { echo "Usage: make restore FILE=backups/<timestamp>"; exit 1; }
	./scripts/restore.sh "$(FILE)"

# --- Quality, Security & Smoke Tests ---
validate: ## Validate Compose configs and shell scripts
	@echo "Validating compose.dev.yml..."
	@docker compose -f compose.dev.yml --env-file .env.dev.example config -q
	@echo "Validating compose.prod.yml..."
	@docker compose -f compose.prod.yml --env-file .env.prod.example config -q
	@echo "Checking shell script syntax..."
	@bash -n scripts/*.sh
	@if command -v shellcheck >/dev/null 2>&1; then shellcheck scripts/*.sh; fi
	@if command -v yamllint >/dev/null 2>&1; then yamllint -c .yamllint.yml .; fi
	@echo "All validations passed."

security-scan: ## Run Trivy IaC misconfiguration scan on infrastructure/
	@if command -v trivy >/dev/null 2>&1; then \
		trivy config --severity HIGH,CRITICAL .; \
	else \
		docker run --rm -v "$$(pwd):/workspace" aquasec/trivy:latest config --severity HIGH,CRITICAL /workspace; \
	fi

smoke-test: ## Verify API (/readyz) and Frontend (/api/health) endpoints (ENV=dev|prod)
	./scripts/smoke-test.sh "$(or $(ENV),dev)"
