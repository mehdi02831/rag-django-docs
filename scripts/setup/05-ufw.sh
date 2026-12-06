#!/usr/bin/env bash
# Phase 5: host firewall. SSH is allowed BEFORE enabling. Safe to re-run.
set -euo pipefail
command -v ufw >/dev/null || sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp comment 'ssh'
sudo ufw --force enable
echo "=== CHECK ==="
sudo ufw status verbose
