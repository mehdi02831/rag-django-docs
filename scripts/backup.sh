#!/usr/bin/env bash
# Back up the index and the evaluation set: a durable local copy (/mnt/data/backups) and a copy in the
# AWS Emulator's S3. The emulator keeps data in memory only, so its copy is lost when it stops or the VM reboots.
# Usage: scripts/backup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"
BUCKET=${BACKUP_BUCKET:-rag-backups}
LOCAL_DIR=${BACKUP_LOCAL_DIR:-/mnt/data/backups}
KEEP_LOCAL=${BACKUP_KEEP_LOCAL:-5}

[ -s data/index/emb.npy ] && [ -s data/index/chunks.jsonl ] || { echo "index missing: nothing to back up"; exit 1; }
[ -w "$LOCAL_DIR" ] || { echo "create $LOCAL_DIR once: sudo mkdir -p $LOCAL_DIR && sudo chown \$USER:\$USER $LOCAL_DIR"; exit 1; }
scripts/emulator.sh status | grep -q "health: ok" || { echo "emulator is not running: scripts/emulator.sh start"; exit 1; }
eval "$(scripts/emulator.sh env)"

ts=$(date -u +%Y%m%dT%H%M%SZ)
name="rag-backup-$ts.tar.gz"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

find data/index eval_set -type f | sort | xargs sha256sum > "$work/MANIFEST.sha256"
tar -czf "$work/$name" -C "$PWD" data/index eval_set -C "$work" MANIFEST.sha256
( cd "$work" && sha256sum "$name" > "$name.sha256" )
size=$(stat -c %s "$work/$name")

cp "$work/$name" "$work/$name.sha256" "$LOCAL_DIR/"
echo "local copy:  $LOCAL_DIR/$name"

aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null || aws s3api create-bucket --bucket "$BUCKET" >/dev/null
aws s3 cp --only-show-errors "$work/$name" "s3://$BUCKET/backups/$name"
aws s3 cp --only-show-errors "$work/$name.sha256" "s3://$BUCKET/backups/$name.sha256"
remote=$(aws s3api head-object --bucket "$BUCKET" --key "backups/$name" --query ContentLength --output text)
[ "$remote" = "$size" ] || { echo "uploaded size $remote differs from local size $size"; exit 1; }
echo "emulator S3: s3://$BUCKET/backups/$name  ($size bytes)"

ls -1t "$LOCAL_DIR"/rag-backup-*.tar.gz | tail -n +$((KEEP_LOCAL + 1)) | while read -r old; do
  rm -f "$old" "$old.sha256"; echo "removed old local backup: $old"
done
echo "files in the manifest: $(wc -l < "$work/MANIFEST.sha256")"
echo "archive sha256: $(cut -d' ' -f1 "$work/$name.sha256")"
