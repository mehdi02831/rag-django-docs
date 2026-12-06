#!/usr/bin/env bash
# Phase 2: git identity + GitHub SSH key. Safe to re-run.
# Usage: ./scripts/02-git-ssh.sh "Your Name" "you@example.com"
set -euo pipefail
NAME="${1:?usage: $0 \"Your Name\" \"email\"}"
EMAIL="${2:?usage: $0 \"Your Name\" \"email\"}"

git config --global user.name  "$NAME"
git config --global user.email "$EMAIL"
git config --global init.defaultBranch main

mkdir -p ~/.ssh && chmod 700 ~/.ssh
if [ ! -f ~/.ssh/id_ed25519 ]; then
  ssh-keygen -t ed25519 -C "vboxuser@Ubuntu2026" -f ~/.ssh/id_ed25519
else
  echo "key already exists, not overwriting"
fi

echo "=== CHECK ==="
git config --global --get user.name
git config --global --get user.email
ls -l ~/.ssh/id_ed25519 ~/.ssh/id_ed25519.pub
echo "=== PUBLIC KEY (safe to share, this is the .pub file) ==="
cat ~/.ssh/id_ed25519.pub
