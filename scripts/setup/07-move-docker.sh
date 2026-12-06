#!/usr/bin/env bash
# Phase 7: move Docker's data (/var/lib/docker and /var/lib/containerd) to the second disk.
# The old folders are renamed to *.old, never deleted.
# Usage: scripts/07-move-docker.sh 2>&1 | tee ~/docker-move.log
set -Eeuo pipefail

MNT=/mnt/data
STAGE="checks"
RECOVERY="Nothing was changed yet."
trap 'echo; echo "FAILED during: $STAGE"; echo "$RECOVERY"' ERR

sudo -v
mountpoint -q "$MNT" || { echo "$MNT is not mounted"; exit 1; }
for d in /var/lib/docker /var/lib/containerd; do
  if mountpoint -q "$d"; then echo "$d is already a mount point: already moved?"; exit 1; fi
  [ ! -e "$d.old" ] || { echo "$d.old already exists: stop and tell Claude"; exit 1; }
done

need=$(sudo du -sk /var/lib/docker /var/lib/containerd | awk '{s+=$1} END{print s}')
avail=$(df -k --output=avail "$MNT" | tail -1 | tr -d ' ')
echo "need about $((need/1024)) MB, available on $MNT: $((avail/1024)) MB"
[ "$avail" -gt $((need / 10 * 12)) ] || { echo "not enough space on $MNT"; exit 1; }

echo "=== BEFORE ==="
df -h / "$MNT" | tail -2
docker volume ls --format '{{.Name}}' | sort
BEFORE=$(curl -s -m 5 -G http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=count_over_time(up{job="prometheus"}[3d])' | jq -r '.data.result[0].value[1] // "n/a"')
echo "prometheus samples in the last 3 days (before): $BEFORE"
echo "$(date -Is) docker move start" >> ~/.m1_log

STAGE="stopping Docker"
RECOVERY="Docker may be stopped. Run: sudo systemctl start containerd docker"
sudo systemctl stop docker.socket docker.service containerd.service
if grep -qE ' /var/lib/(docker|containerd)(/| )' /proc/self/mountinfo; then
  echo "mounts are still active under Docker's folders:"
  grep -E ' /var/lib/(docker|containerd)(/| )' /proc/self/mountinfo | cut -d' ' -f5
  exit 1
fi

STAGE="copying data (the old folders are untouched)"
RECOVERY="The old folders are intact. Start Docker again: sudo systemctl start containerd docker"
sudo mkdir -p "$MNT/docker" "$MNT/containerd"
sudo rsync -aHAXSx --numeric-ids --info=stats1 /var/lib/docker/ "$MNT/docker/"
sudo rsync -aHAXSx --numeric-ids --info=stats1 /var/lib/containerd/ "$MNT/containerd/"

STAGE="verifying the copy"
for name in docker containerd; do
  left=$(sudo rsync -aHAXSxn --numeric-ids --itemize-changes "/var/lib/$name/" "$MNT/$name/" | wc -l)
  echo "$name: $left differences after the copy (expect 0)"
  [ "$left" = 0 ] || { echo "the copy is not identical: stop"; exit 1; }
done

STAGE="switching the folders"
RECOVERY="Old data: /var/lib/docker.old and /var/lib/containerd.old. Roll back with: sudo umount /var/lib/docker /var/lib/containerd; sudo rmdir /var/lib/docker /var/lib/containerd; sudo mv /var/lib/docker.old /var/lib/docker; sudo mv /var/lib/containerd.old /var/lib/containerd; restore /etc/fstab from /etc/fstab.bak-pre-dockermove; sudo systemctl start containerd docker"
sudo mv /var/lib/docker /var/lib/docker.old
sudo mv /var/lib/containerd /var/lib/containerd.old
sudo mkdir /var/lib/docker /var/lib/containerd

if ! grep -q ' /var/lib/docker ' /etc/fstab; then
  sudo cp -a /etc/fstab /etc/fstab.bak-pre-dockermove
  { cat /etc/fstab; echo; echo "# Docker data lives on the second disk (moved $(date +%F))"
    echo "$MNT/docker /var/lib/docker none bind,nofail,x-systemd.requires-mounts-for=$MNT 0 0"
    echo "$MNT/containerd /var/lib/containerd none bind,nofail,x-systemd.requires-mounts-for=$MNT 0 0"
  } | sudo tee /etc/fstab.new >/dev/null
  sudo mv /etc/fstab.new /etc/fstab
fi
sudo mkdir -p /etc/systemd/system/docker.service.d /etc/systemd/system/containerd.service.d
printf '[Unit]\nRequiresMountsFor=/var/lib/docker /var/lib/containerd\n' \
  | sudo tee /etc/systemd/system/docker.service.d/10-data-disk.conf >/dev/null
printf '[Unit]\nRequiresMountsFor=/var/lib/containerd\n' \
  | sudo tee /etc/systemd/system/containerd.service.d/10-data-disk.conf >/dev/null
sudo systemctl daemon-reload
sudo mount /var/lib/docker
sudo mount /var/lib/containerd
findmnt /var/lib/docker; findmnt /var/lib/containerd

STAGE="starting Docker"
RECOVERY="The data is switched. Check: sudo systemctl status docker; journalctl -u docker -n 30. To roll back, see the RECOVERY text printed in the previous stage (it is in this script)."
sudo systemctl start containerd.service docker.socket docker.service
for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 2; done
docker info >/dev/null

echo "=== AFTER ==="
docker info 2>/dev/null | grep -E "Docker Root Dir|Storage Driver" || true
docker volume ls --format '{{.Name}}' | sort
docker images --format '{{.Repository}}  {{.Size}}' || true
sleep 40
docker compose -f ~/rag-django-docs/docker-compose.yml ps --format 'table {{.Name}}\t{{.Status}}' || true
AFTER=$(curl -s -m 5 -G http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=count_over_time(up{job="prometheus"}[3d])' | jq -r '.data.result[0].value[1] // "n/a"')
echo "prometheus samples in the last 3 days (after): $AFTER   (before: $BEFORE)"
df -h / "$MNT" | tail -2
echo "$(date -Is) docker move done" >> ~/.m1_log
echo "NOTE: the old folders are kept as *.old, so root space is not freed yet."
