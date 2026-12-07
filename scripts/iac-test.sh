#!/usr/bin/env bash
# OpenTofu against the AWS Emulator: plan, apply, idempotence, and recovery after an emulator restart.
# Usage: scripts/iac-test.sh 2>&1 | tee ~/iac-test.log
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"
T0=$SECONDS
B=rag-backups
RESULTS=()

TOFU() { tofu -chdir=infra "$@"; }
pass() { RESULTS+=("PASS  $1"); echo "PASS  $1"; }
fail() { RESULTS+=("FAIL  $1"); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then pass "$1 ($3)"; else fail "$1 (expected '$2', got '$3')"; fi; }
step() { echo; echo "=== $* ==="; }

load_env() { eval "$(scripts/emulator.sh env)"; }
plan() {   # sets PLAN_RC; prints the key lines
  local out
  out=$(TOFU plan -input=false -detailed-exitcode -no-color 2>&1); PLAN_RC=$?
  echo "$out" | grep -E '^Plan:|^No changes|Error' | head -8
  [ "$PLAN_RC" = 1 ] && echo "$out" | tail -25
  echo "plan exit code: $PLAN_RC (0 = no changes, 2 = changes, 1 = error)"
}
apply() {  # sets APPLY_RC
  local out
  out=$(TOFU apply -input=false -auto-approve -no-color 2>&1); APPLY_RC=$?
  echo "$out" | grep -E '^Apply complete|Error' | head -8
  [ "$APPLY_RC" != 0 ] && echo "$out" | tail -25
  return 0
}
readback() {
  check "versioning" Enabled "$(aws s3api get-bucket-versioning --bucket $B --query Status --output text 2>&1 | tail -1)"
  check "encryption" AES256 "$(aws s3api get-bucket-encryption --bucket $B --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text 2>&1 | tail -1)"
  check "public access block" True "$(aws s3api get-public-access-block --bucket $B --query 'PublicAccessBlockConfiguration.BlockPublicAcls' --output text 2>&1 | tail -1)"
  check "tag project" rag-django-docs "$(aws s3api get-bucket-tagging --bucket $B --query 'TagSet[?Key==`project`].Value | [0]' --output text 2>&1 | tail -1)"
  check "lifecycle days" 30 "$(aws s3api get-bucket-lifecycle-configuration --bucket $B --query 'Rules[0].Expiration.Days' --output text 2>&1 | tail -1)"
}
backup_and_restore() {
  scripts/backup.sh | tail -3
  t=$SECONDS
  d=$(mktemp -d "$HOME/iac-restore.XXXXXX")
  if scripts/restore.sh s3 latest "$d" && diff -r data/index "$d/data/index" && diff -r eval_set "$d/eval_set"; then
    pass "backup, then restore from the emulator, identical files ($((SECONDS - t)) s)"
  else
    fail "backup/restore against the bucket created by OpenTofu"
  fi
  rm -rf "$d"
}

step "emulator up, environment loaded"
scripts/emulator.sh status | grep -q "health: ok" || scripts/emulator.sh start || exit 1
load_env
tofu version | head -1
if aws s3api head-bucket --bucket "$B" 2>/dev/null; then
  echo "bucket $B already exists in the emulator, so OpenTofu did not create it."
  echo "Stop here. Remove it yourself (aws s3 rb s3://$B --force) if its contents do not matter."
  exit 1
fi
TOFU init -input=false -no-color | tail -3

step "1. first plan (expect: 5 to add)"
plan; check "first plan exit code" 2 "$PLAN_RC"
step "2. apply"
t=$SECONDS; apply; echo "apply took $((SECONDS - t)) s"; check "apply exit code" 0 "$APPLY_RC"
step "3. settings read back through the AWS CLI"
readback
step "4. second plan (idempotence: expect no changes)"
plan; check "second plan exit code" 0 "$PLAN_RC"
step "5. second apply (expect 0 added, 0 changed, 0 destroyed)"
apply; check "second apply exit code" 0 "$APPLY_RC"
check "resources in the state" 5 "$(TOFU state list | wc -l)"
step "6. backup and restore through the bucket OpenTofu created"
backup_and_restore

step "7. emulator restart: every bucket and object is lost"
scripts/emulator.sh stop
scripts/emulator.sh start || exit 1
load_env
check "buckets listed after the restart" 0 "$(aws s3api list-buckets --query 'length(Buckets)' --output text 2>&1 | tail -1)"
step "8. plan after the restart (expect: 5 to add again)"
plan; check "plan after restart exit code" 2 "$PLAN_RC"
step "9. apply, verify, back up and restore again"
t=$SECONDS; apply; echo "recovery apply took $((SECONDS - t)) s"; check "recovery apply exit code" 0 "$APPLY_RC"
readback
backup_and_restore

step "RESULT ($((SECONDS - T0)) s)"
printf '%s\n' "${RESULTS[@]}"
if printf '%s\n' "${RESULTS[@]}" | grep -q '^FAIL'; then echo "SOME CHECKS FAILED"; exit 1; else echo "ALL CHECKS PASSED"; fi
