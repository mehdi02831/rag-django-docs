#!/usr/bin/env bash
# End-to-end test: backup, restore from the emulator and from the local copy, compare with the live files,
# and prove that a corrupted archive is rejected.  Usage: scripts/backup-test.sh 2>&1 | tee ~/backup-test.log
set -euo pipefail
cd "$(dirname "$0")/.."
LOCAL_DIR=${BACKUP_LOCAL_DIR:-/mnt/data/backups}
T0=$SECONDS

scripts/emulator.sh status | grep -q "health: ok" || scripts/emulator.sh start
t=$SECONDS; scripts/backup.sh; echo "backup took $((SECONDS - t)) s"

for src in s3 local; do
  target=$(mktemp -d "$HOME/restore-test-$src.XXXXXX")
  t=$SECONDS
  scripts/restore.sh "$src" latest "$target"
  echo "restore from $src took $((SECONDS - t)) s"
  diff -r data/index "$target/data/index"
  diff -r eval_set "$target/eval_set"
  echo "restored files are identical to the live files ($src)"
  rm -rf "$target"
done

echo "=== negative test: a corrupted archive must be refused ==="
bad=$(mktemp -d)
latest=$(ls -1 "$LOCAL_DIR"/rag-backup-*.tar.gz | sort | tail -1)
cp "$latest" "$latest.sha256" "$bad/"
f="$bad/$(basename "$latest")"
orig=$(dd if="$f" bs=1 skip=1000 count=1 2>/dev/null | od -An -tu1 | tr -d ' ')
new=$(( (orig + 1) % 256 ))
printf "\\x$(printf '%02x' "$new")" | dd of="$f" bs=1 seek=1000 conv=notrunc 2>/dev/null
tgt=$(mktemp -d "$HOME/restore-test-bad.XXXXXX")
if BACKUP_LOCAL_DIR="$bad" scripts/restore.sh local latest "$tgt"; then
  echo "FAIL: a corrupted archive was accepted"; exit 1
else
  echo "corrupted archive rejected (expected)"
fi
echo "extracted anything from the corrupted archive? $(ls -A "$tgt" | wc -l) entries (expect 0)"
rm -rf "$bad" "$tgt"
echo "TOTAL: $((SECONDS - T0)) s; ALL CHECKS PASSED"
