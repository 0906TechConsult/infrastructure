#!/usr/bin/env bash
# ==============================================================================
# 0906 Technologies — Ubuntu 22.04/24.04 & Debian 12 Server Bootstrap & Hardening
# Run as root on a fresh VPS: sudo ./scripts/provision-server.sh
# ==============================================================================
set -euo pipefail

DEPLOY_USER="${DEPLOY_USER:-deploy}"
APP_DIR="${APP_DIR:-/opt/0906tech}"
SWAP_SIZE="${SWAP_SIZE:-2G}"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Error: Run this script as root (sudo ./scripts/provision-server.sh)." >&2
  exit 1
fi

echo "==> [1/8] Updating apt packages & installing baseline security tools..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y --no-install-recommends \
  ca-certificates curl gnupg lsb-release ufw fail2ban \
  unattended-upgrades chrony apache2-utils jq git

echo "==> [2/8] Enabling NTP time synchronization (chrony) & automatic security updates..."
systemctl enable --now chrony
dpkg-reconfigure -f noninteractive unattended-upgrades

echo "==> [3/8] Creating non-root '${DEPLOY_USER}' user..."
if ! id "${DEPLOY_USER}" >/dev/null 2>&1; then
  useradd -m -s /bin/bash -G sudo "${DEPLOY_USER}"
  echo "${DEPLOY_USER} ALL=(ALL) NOPASSWD: /usr/bin/docker, /usr/bin/systemctl" > "/etc/sudoers.d/${DEPLOY_USER}"
  chmod 440 "/etc/sudoers.d/${DEPLOY_USER}"
fi

DEPLOY_SSH_DIR="/home/${DEPLOY_USER}/.ssh"
DEPLOY_KEYS="${DEPLOY_SSH_DIR}/authorized_keys"
mkdir -p "${DEPLOY_SSH_DIR}"
if [[ ! -s "${DEPLOY_KEYS}" ]]; then
  if [[ -n "${SUDO_USER:-}" && -s "/home/${SUDO_USER}/.ssh/authorized_keys" ]]; then
    cp "/home/${SUDO_USER}/.ssh/authorized_keys" "${DEPLOY_KEYS}"
  elif [[ -s /root/.ssh/authorized_keys ]]; then
    cp /root/.ssh/authorized_keys "${DEPLOY_KEYS}"
  fi
fi
chown -R "${DEPLOY_USER}:${DEPLOY_USER}" "${DEPLOY_SSH_DIR}"
chmod 700 "${DEPLOY_SSH_DIR}"
chmod 600 "${DEPLOY_KEYS}" 2>/dev/null || true

if [[ ! -s "${DEPLOY_KEYS}" ]]; then
  echo "ERROR: ${DEPLOY_KEYS} is missing or empty. Refusing to disable password/root SSH to prevent lockout!" >&2
  exit 1
fi

echo "==> [4/8] Hardening SSH daemon..."
cat >/etc/ssh/sshd_config.d/99-0906-hardening.conf <<EOF
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
ChallengeResponseAuthentication no
MaxAuthTries 3
X11Forwarding no
AllowUsers ${DEPLOY_USER}
EOF
sshd -t
systemctl reload ssh || systemctl reload sshd

echo "==> [5/8] Configuring UFW firewall (22, 80, 443) & fail2ban..."
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment 'SSH'
ufw allow 80/tcp comment 'HTTP (Traefik redirect)'
ufw allow 443/tcp comment 'HTTPS (Traefik)'
ufw allow 443/udp comment 'HTTP/3 QUIC (Traefik)'
ufw --force enable
systemctl enable --now fail2ban

echo "==> [6/8] Configuring swap (${SWAP_SIZE}) & kernel sysctl tuning..."
if ! swapon --show | grep -q '/swapfile'; then
  fallocate -l "${SWAP_SIZE}" /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

cat >/etc/sysctl.d/99-0906-hardening.conf <<'EOF'
# TCP BBR & network performance
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096

# SYN flood & spoofing protection
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0

# Redis & swap tuning
vm.overcommit_memory = 1
vm.swappiness = 10
EOF
sysctl --system

echo "==> [7/8] Installing Docker Engine + Compose v2 & hardening daemon..."
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi
usermod -aG docker "${DEPLOY_USER}"

mkdir -p /etc/docker
cat >/etc/docker/daemon.json <<'EOF'
{
  "live-restore": true,
  "userland-proxy": false,
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "5"
  }
}
EOF
systemctl enable --now docker
systemctl restart docker

echo "==> [8/8] Creating application directory ${APP_DIR}..."
mkdir -p "${APP_DIR}/backups"
chown -R "${DEPLOY_USER}:${DEPLOY_USER}" "${APP_DIR}"

echo "Server provisioning complete! Next steps:"
echo "  1. Log in as '${DEPLOY_USER}' via SSH."
echo "  2. Clone infrastructure into ${APP_DIR}/infrastructure."
echo "  3. Run 'make init-env && make generate-secrets' and configure .env.prod."
echo "  4. Run 'make prod-deploy'."
