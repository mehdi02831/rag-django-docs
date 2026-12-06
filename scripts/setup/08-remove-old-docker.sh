#!/usr/bin/env bash
# Phase 8: permanently delete the renamed old Docker folders after the move to the second disk is verified.
set -euo pipefail
OLD1=/var/lib/docker.old
OLD2=/var/lib/containerd.old

for d in /var/lib/docker /var/lib/containerd; do
  src=$(findmnt -no SOURCE "$d" || true)
  case "$src" in
    /dev/sdb1*) ;;
    *) echo "$d is not mounted from /dev/sdb1 (got: '$src'). Stop."; exit 1 ;;
  esac
done
[ "$(docker info --format '{{.DockerRootDir}}')" = /var/lib/docker ] || { echo "unexpected Docker root. Stop."; exit 1; }
running=$(docker ps -q | wc -l)
[ "$running" -ge 5 ] || { echo "only $running containers running (expected 5). Stop."; exit 1; }

for d in "$OLD1" "$OLD2"; do
  if findmnt "$d" >/dev/null 2>&1; then echo "$d is a mount point. Stop."; exit 1; fi
done

echo "=== about to delete permanently ==="
sudo du -sh "$OLD1" "$OLD2" 2>/dev/null || true
df -h / | tail -1
read -r -p "Type DELETE to remove these two folders: " answer
[ "$answer" = DELETE ] || { echo "cancelled, nothing deleted"; exit 0; }

sudo rm -rf --one-file-system "$OLD1" "$OLD2"
echo "$(date -Is) old docker folders removed" >> ~/.m1_log
echo "=== AFTER ==="
ls -d "$OLD1" "$OLD2" 2>&1 || true
df -h / /mnt/data | tail -2
