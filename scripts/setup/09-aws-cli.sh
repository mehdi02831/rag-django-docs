#!/usr/bin/env bash
# Phase 9: AWS CLI v2 for the current user (AWS's install script; installs into ~/.local). Safe to re-run.
set -euo pipefail
if command -v aws >/dev/null 2>&1; then echo "already installed:"; aws --version; exit 0; fi
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
curl -fsSLo "$tmp" https://awscli.amazonaws.com/v2/install.sh
echo "downloaded $(wc -l < "$tmp") lines; the first lines:"
head -12 "$tmp"
echo "----- running it -----"
bash "$tmp"
ORIGINAL_PATH="$PATH"
export PATH="$HOME/.local/bin:$PATH"
echo "=== CHECK ==="
command -v aws
aws --version
case ":$ORIGINAL_PATH:" in
  *":$HOME/.local/bin:"*) echo "~/.local/bin is on your PATH" ;;
  *) echo "NOTE: ~/.local/bin is not on this shell's PATH; open a new terminal or run: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac
df -h / | tail -1
