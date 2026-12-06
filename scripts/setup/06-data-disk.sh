#!/usr/bin/env bash
# Phase 6: partition, format and mount the second virtual disk at /mnt/data.
# Refuses to touch a disk that is not empty or that holds the root filesystem. Safe to re-run.
set -euo pipefail
DISK=/dev/sdb
PART=${DISK}1
MNT=/mnt/data

if mountpoint -q "$MNT"; then
  echo "$MNT is already mounted:"; findmnt "$MNT"; exit 0
fi
[ -b "$DISK" ] || { echo "$DISK not found"; exit 1; }

ROOT_DISK=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
[ "/dev/$ROOT_DISK" != "$DISK" ] || { echo "$DISK holds the root filesystem. Stop."; exit 1; }

if [ -n "$(lsblk -no FSTYPE "$DISK")" ] || lsblk -no TYPE "$DISK" | grep -q part || [ -n "$(sudo wipefs -n "$DISK")" ]; then
  echo "$DISK is not empty. Stop and tell Claude."; lsblk "$DISK"; exit 1
fi

printf 'label: gpt\n,,L\n' | sudo sfdisk --quiet "$DISK"
sudo udevadm settle
sudo mkfs.ext4 -q -L dockerdata "$PART"
UUID=$(sudo blkid -s UUID -o value "$PART")
sudo mkdir -p "$MNT"
sudo mount "$PART" "$MNT"

if ! grep -q "$UUID" /etc/fstab; then
  sudo cp -a /etc/fstab /etc/fstab.bak-pre-datadisk
  { cat /etc/fstab; echo; echo "# second virtual disk, Docker data (added $(date +%F))"; \
    echo "UUID=$UUID $MNT ext4 defaults,nofail 0 2"; } | sudo tee /etc/fstab.new >/dev/null
  sudo mv /etc/fstab.new /etc/fstab
fi
sudo systemctl daemon-reload
sudo umount "$MNT"
sudo mount -a

echo "=== CHECK ==="
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$DISK"
findmnt "$MNT"
df -h "$MNT" | tail -1
grep -n "$MNT" /etc/fstab
sudo touch "$MNT/.write-test" && sudo rm "$MNT/.write-test" && echo "write ok"
