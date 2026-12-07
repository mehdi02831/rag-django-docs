#!/usr/bin/env bash
# Phase 10: AWS Emulator (Debian package, amd64), signature verified against AWS's published fingerprint.
# Usage: scripts/setup/10-aws-emulator.sh [version]
# Default: the highest version in versions.json whose package is downloadable (checked among the 15 highest);
# if none is, the latest/ package. Prints the sha256 of the installed .deb so the exact build can be recorded.
set -euo pipefail
BASE=https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS
EXPECTED_FPR=98BCF336A3BE53B734E967C52E5BF49BD940F624

status() { curl -s -o /dev/null -w '%{http_code}' -I "$1" || true; }

VERSION=""; URL=""
if [ -n "${1:-}" ]; then
  VERSION=$1
  URL="$BASE/aws-emulator_${VERSION}-1_amd64.deb"
  [ "$(status "$URL")" = 200 ] || { echo "version $VERSION is not downloadable"; exit 1; }
else
  for v in $(curl -fsS "$BASE/versions.json" | jq -r '.versions[].version' | sort -V | tac | head -15); do
    code=$(status "$BASE/aws-emulator_${v}-1_amd64.deb")
    echo "  $v -> $code"
    if [ "$code" = 200 ]; then VERSION=$v; URL="$BASE/aws-emulator_${v}-1_amd64.deb"; break; fi
  done
  if [ -z "$URL" ]; then
    echo "no versioned package is downloadable among the 15 highest; using latest/"
    URL="$BASE/latest/aws-emulator_amd64.deb"
  fi
fi
echo "package URL: $URL"

if [ -n "$VERSION" ] && command -v aws-emulator >/dev/null 2>&1 && aws-emulator -v 2>&1 | grep -q "$VERSION"; then
  echo "already installed:"; aws-emulator -v; exit 0
fi

sudo -v
PKG=$(basename "$URL")
work=$(mktemp -d)
chmod 755 "$work"
trap 'rm -rf "$work"' EXIT
cd "$work"

curl -fsSLO "$URL"
curl -fsSLO "$URL.sig"
curl -fsSLo aws-publishing.asc https://downloads.aws.com/keys/gpg/current.asc
ls -l "$PKG"

export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --import aws-publishing.asc
FPR=$(gpg --batch --with-colons --fingerprint ssm-publishing@amazon.com | awk -F: '/^fpr:/{print $10; exit}')
echo "key fingerprint: $FPR"
[ "$FPR" = "$EXPECTED_FPR" ] || { echo "FINGERPRINT MISMATCH: do not install"; exit 1; }
gpg --batch --verify "$PKG.sig" "$PKG"
echo "sha256 of the package: $(sha256sum "$PKG" | cut -d' ' -f1)"

sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "./$PKG"

mkdir -p ~/.aws/emulator
cat > ~/.aws/emulator/config.toml <<'TOML'
[telemetry]
enabled = false
TOML

echo "=== CHECK ==="
aws-emulator -v
command -v aws-emulator
cat ~/.aws/emulator/config.toml
df -h / | tail -1
