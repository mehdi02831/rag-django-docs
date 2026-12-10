#!/usr/bin/env bash
# Read-only: where the disk space is. Changes nothing. Usage: scripts/disk-report.sh 2>&1 | tee ~/disk-report.log
set -uo pipefail
sudo -v
echo "=== filesystems ==="; df -h / /mnt/data
echo "=== Docker (its data lives on /mnt/data) ==="; docker system df 2>&1
docker image ls --format '{{.Repository}}:{{.Tag}}  {{.Size}}' 2>&1
echo "=== biggest top-level folders on / ==="; sudo du -xh / --max-depth=1 2>/dev/null | sort -h | tail -8
echo "=== project and tool folders ==="
du -sh ~/rag-django-docs/data/django ~/rag-django-docs/data/index ~/rag-django-docs/infra/.terraform \
  ~/.cache/hf-docker ~/.local/share/aws-cli ~/.aws/emulator ~/.vscode-server /opt/aws-emulator \
  /mnt/data/backups ~/restore-* ~/iac-restore.* 2>/dev/null
echo "=== snaps ==="; snap list --all 2>/dev/null | awk 'NR==1 || /disabled/ || /brave|firefox|gnome|mesa|snap-store/'
echo "=== apt cache, journal, kernels ==="
sudo du -sh /var/cache/apt 2>/dev/null; journalctl --disk-usage
dpkg -l 'linux-image-*' 2>/dev/null | awk '/^ii/{print $2, $3}'; echo "running: $(uname -r)"
echo "=== swap file ==="; ls -lh /swapfile
