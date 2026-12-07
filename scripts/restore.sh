#!/usr/bin/env bash
# Restore a backup into a STAGING folder. It never touches data/index.
# Usage: scripts/restore.sh s3|local [archive-name|latest] [target-dir]
# Checks the archive's sha256, extracts it, then checks every file against the manifest inside the archive.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"
SRC=${1:?usage: $0 s3|local [archive-name|latest] [target-dir]}
WHICH=${2:-latest}
BUCKET=${BACKUP_BUCKET:-rag-backups}
LOCAL_DIR=${BACKUP_LOCAL_DIR:-/mnt/data/backups}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

case "$SRC" in
  s3)
    scripts/emulator.sh status | grep -q "health: ok" || { echo "emulator is not running"; exit 1; }
    eval "$(scripts/emulator.sh env)"
    if [ "$WHICH" = latest ]; then
      key=$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix backups/rag-backup- \
            --query 'Contents[?ends_with(Key, `.tar.gz`)].Key' --output text | tr '\t' '\n' | sort | tail -1)
    else
      key="backups/$WHICH"
    fi
    { [ -n "$key" ] && [ "$key" != None ]; } || { echo "no backup found in s3://$BUCKET"; exit 1; }
    name=$(basename "$key")
    aws s3 cp --only-show-errors "s3://$BUCKET/$key" "$work/$name"
    aws s3 cp --only-show-errors "s3://$BUCKET/$key.sha256" "$work/$name.sha256"
    ;;
  local)
    if [ "$WHICH" = latest ]; then
      file=$(ls -1 "$LOCAL_DIR"/rag-backup-*.tar.gz 2>/dev/null | sort | tail -1)
    else
      file="$LOCAL_DIR/$WHICH"
    fi
    [ -n "$file" ] && [ -f "$file" ] || { echo "no local backup found in $LOCAL_DIR"; exit 1; }
    name=$(basename "$file")
    cp "$file" "$file.sha256" "$work/"
    ;;
  *) echo "source must be s3 or local"; exit 2 ;;
esac

TARGET=${3:-$HOME/restore-staging/${name%.tar.gz}}
mkdir -p "$TARGET"
[ -z "$(ls -A "$TARGET")" ] || { echo "target $TARGET is not empty: refusing to mix files"; exit 1; }

echo "restoring $name from $SRC"
( cd "$work" && sha256sum -c "$name.sha256" ) || { echo "ARCHIVE CHECKSUM MISMATCH: not extracting"; exit 1; }
tar -xzf "$work/$name" -C "$TARGET"
( cd "$TARGET" && sha256sum -c --quiet MANIFEST.sha256 ) || { echo "MANIFEST MISMATCH after extraction"; exit 1; }
echo "restored to $TARGET: $(wc -l < "$TARGET/MANIFEST.sha256") files, checksums ok"
