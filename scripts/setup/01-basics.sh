#!/usr/bin/env bash
# Phase 1: system basics. Safe to re-run.
set -euo pipefail

PKGS=(build-essential git curl wget unzip jq tree htop nano
      ca-certificates gnupg python3-venv python3-pip make)

APT="sudo env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get"
$APT update
$APT upgrade -y
$APT install -y "${PKGS[@]}"

echo "=== CHECK ==="
missing=0
for t in gcc make git curl wget unzip jq tree htop nano gpg python3 pip3; do
  if command -v "$t" >/dev/null 2>&1; then
    echo "ok       $t"
  else
    echo "MISSING  $t"; missing=1
  fi
done
python3 --version
python3 -m venv --help >/dev/null 2>&1 && echo "ok       venv" || { echo "MISSING  venv"; missing=1; }
[ -f /var/run/reboot-required ] && echo "NOTE: reboot required (kernel/libs updated)" || echo "no reboot needed"
exit $missing
