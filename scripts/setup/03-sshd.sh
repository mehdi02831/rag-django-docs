#!/usr/bin/env bash
# Phase 3a: SSH server. Safe to re-run.
set -euo pipefail
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server
sudo systemctl enable --now ssh

echo "=== CHECK ==="
systemctl is-active ssh || true
systemctl is-enabled ssh || true
sudo ss -tlnp | grep ':22 ' || echo "NOTHING LISTENING ON 22"
sudo sshd -t && echo "sshd config valid"
echo "=== VM host key fingerprint (compare when Windows asks) ==="
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
