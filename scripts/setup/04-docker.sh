#!/usr/bin/env bash
# Phase 4: Docker Engine + Compose plugin from Docker's official apt repo. Safe to re-run.
set -euo pipefail
APT="sudo env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get"

# 1. Remove unofficial packages that conflict (none expected on a fresh VM)
old=$(dpkg --get-selections docker.io docker-compose docker-compose-v2 docker-doc \
      docker-buildx podman-docker containerd runc 2>/dev/null | cut -f1 || true)
if [ -n "$old" ]; then $APT remove -y $old; fi

# 2. Docker's signing key
$APT update
$APT install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# 3. The repository (whole file rewritten each run)
sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<REPO
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
REPO
$APT update

# 4. Install
$APT install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker

# 5. Let vboxuser run docker without sudo (takes effect at next login)
sudo usermod -aG docker "$USER"

echo "=== CHECK ==="
sudo docker --version
sudo docker compose version
systemctl is-active docker
systemctl is-enabled docker
sudo docker run --rm hello-world | head -3
df -h / | tail -1
