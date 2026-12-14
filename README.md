# 0906 Technologies — Enterprise Infrastructure

Production-grade Docker orchestration, Traefik v3 edge ingress, server hardening, verified backups, and CI/CD for **0906 Technologies** (`../backend` and `../frontend`).

## Architecture Highlights

- **Edge Ingress & TLS**: Traefik v3 with HTTP/3, Let's Encrypt ACME (`EC256`), TLS 1.2+ modern ciphers, HSTS preload, tiered rate limiting, and `www` → apex redirects.
- **Zero-Trust Socket Access**: `tecnativa/docker-socket-proxy` (read-only) isolates `/var/run/docker.sock` from Traefik and Dozzle.
- **Network Segmentation**: `proxy` (ingress) vs `internal` (`internal: true`, no internet egress or host ports for Postgres/Redis/Worker/Backup).
- **Least-Privilege Containers**: `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges:true`, `pids_limit`, and explicit CPU/memory limits.
- **Verified Backups**: Automated daily `pg_dump -Fc` + `pg_restore --list` verification + MinIO snapshot + `SHA256SUMS` manifest + retention pruning.
- **Lightweight Ops**: Dozzle real-time log viewer (`logs.<DOMAIN>`) and Uptime Kuma (`status.<DOMAIN>`).

---

## Quick Start (Local Development)

Ensure `backend`, `frontend`, and `infrastructure` are cloned as sibling directories:

```text
0906_Technologies/
├── backend/
├── frontend/
└── infrastructure/
```

```bash
make init-env          # Creates .env.dev and .env.prod from templates
make doctor            # Verifies Docker, sibling repos, and tooling
make dev               # Starts Postgres, Redis, MinIO, Mailpit, API (Air), Worker, Frontend (HMR)
```

Local endpoints:
- Frontend: `http://localhost:3000`
- Backend API: `http://localhost:8080` (`/readyz`)
- MinIO Console: `http://localhost:9001`
- Mailpit UI: `http://localhost:8025`

---

## Production Server Setup & Deployment

### 1. Provision & Harden Ubuntu/Debian Server

```bash
sudo ./scripts/provision-server.sh
```

This creates a `deploy` user, hardens SSH, configures `ufw` (`22`, `80`, `443`), enables `fail2ban` + `unattended-upgrades` + `chrony`, tunes `sysctl` (TCP BBR, SYN cookies, Redis overcommit), and installs/hardens Docker Engine.

### 2. Configure DNS

Point `A`/`AAAA` records to your server IP:
- `<DOMAIN>`, `www.<DOMAIN>` → Frontend
- `api.<DOMAIN>` → Backend API
- `s3.<DOMAIN>` → MinIO S3 API
- `traefik.<DOMAIN>`, `logs.<DOMAIN>`, `status.<DOMAIN>` → Ops dashboards

### 3. Initialize Production Secrets & Deploy

```bash
make init-env
make generate-secrets
# Edit .env.prod to set DOMAIN, ACME_EMAIL, SMTP_PASSWORD, and htpasswd hashes:
# htpasswd -nbB admin 'your-strong-password' | sed 's/\$/\$\$/g'
make prod-deploy
```

### 4. Common Operations

```bash
make help              # Show all categorized Makefile targets
make validate          # Validate Compose configs & shell scripts
make security-scan     # Run Trivy IaC misconfiguration scan
make backup            # Run immediate verified Postgres + MinIO backup
make restore FILE=backups/<timestamp>
make smoke-test        # Probe /readyz and /api/health
```
