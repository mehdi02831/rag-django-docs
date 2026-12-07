#!/usr/bin/env bash
# Which S3 bucket reads and settings does the AWS Emulator answer? Uses a temporary bucket and deletes it.
# Usage: scripts/s3-probe.sh 2>&1 | tee ~/s3-probe.log
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"
scripts/emulator.sh status | grep -q "health: ok" || { echo "emulator is not running: scripts/emulator.sh start"; exit 1; }
eval "$(scripts/emulator.sh env)"
B="probe-$RANDOM$RANDOM"
aws s3api create-bucket --bucket "$B" >/dev/null || { echo "cannot create the probe bucket"; exit 1; }
trap 'aws s3 rb "s3://$B" --force >/dev/null 2>&1 || true' EXIT
notimpl=0

try() {   # label, command...
  local label=$1; shift
  local out
  if out=$("$@" 2>&1); then
    printf 'OK            %s\n' "$label"
  elif echo "$out" | grep -qi -E 'NotImplemented|501'; then
    printf 'NOT-IMPLEMENTED  %s\n' "$label"; notimpl=$((notimpl + 1))
  else
    code=$(echo "$out" | sed -n 's/.*An error occurred (\([A-Za-z0-9]*\)).*/\1/p' | head -1)
    printf 'answered      %s  (error: %s)\n' "$label" "${code:-?}"
  fi
}

echo "=== reads on a fresh bucket (an AWS 'not configured' error is normal and counts as answered) ==="
for op in get-bucket-location get-bucket-acl get-bucket-cors get-bucket-website get-bucket-versioning \
          get-bucket-accelerate-configuration get-bucket-request-payment get-bucket-logging \
          get-bucket-lifecycle-configuration get-bucket-replication get-bucket-encryption \
          get-object-lock-configuration get-bucket-tagging get-bucket-policy get-public-access-block \
          get-bucket-ownership-controls; do
  try "$op" aws s3api "$op" --bucket "$B"
done

echo "=== settings we might manage ==="
try put-bucket-versioning aws s3api put-bucket-versioning --bucket "$B" --versioning-configuration Status=Enabled
try put-bucket-encryption aws s3api put-bucket-encryption --bucket "$B" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
try put-public-access-block aws s3api put-public-access-block --bucket "$B" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
try put-bucket-tagging aws s3api put-bucket-tagging --bucket "$B" --tagging 'TagSet=[{Key=project,Value=rag-django-docs}]'
try put-bucket-lifecycle aws s3api put-bucket-lifecycle-configuration --bucket "$B" \
  --lifecycle-configuration '{"Rules":[{"ID":"expire-old-backups","Status":"Enabled","Filter":{"Prefix":"backups/"},"Expiration":{"Days":30}}]}'

echo "=== read-backs (do the settings actually stick?) ==="
echo "versioning:   $(aws s3api get-bucket-versioning --bucket "$B" --query Status --output text 2>&1 | tail -1)"
echo "encryption:   $(aws s3api get-bucket-encryption --bucket "$B" --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text 2>&1 | tail -1)"
echo "public block: $(aws s3api get-public-access-block --bucket "$B" --query 'PublicAccessBlockConfiguration.BlockPublicAcls' --output text 2>&1 | tail -1)"
echo "tags:         $(aws s3api get-bucket-tagging --bucket "$B" --query 'TagSet[0].Value' --output text 2>&1 | tail -1)"
echo "lifecycle:    $(aws s3api get-bucket-lifecycle-configuration --bucket "$B" --query 'Rules[0].Expiration.Days' --output text 2>&1 | tail -1)"

echo "=== cleanup ==="
if aws s3 rb "s3://$B" --force >/dev/null 2>&1; then echo "temporary bucket deleted: OK"; else echo "temporary bucket deletion FAILED"; fi
echo "operations answered with NotImplemented: $notimpl"
