#!/usr/bin/env bash
# Run the same lint + tests as CI, in a throwaway container.
# Usage: scripts/ci-local.sh        (check only)
#        scripts/ci-local.sh fix    (let ruff apply its safe fixes first)
set -euo pipefail
cd "$(dirname "$0")/.."
FIX=""
[ "${1:-}" = "fix" ] && FIX="--fix"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e PYTHONDONTWRITEBYTECODE=1 \
  -e FIX="$FIX" -v "$PWD":/w -w /w python:3.12-slim sh -c '
    set -e
    pip install -q --user -r requirements-ci.txt 2>&1 | tail -1
    python -m ruff --version
    python -m ruff check --no-cache $FIX src tests
    echo "ruff ok"
    python -m pytest
    echo "--- versions used ---"
    pip list --user --format=freeze | grep -i -E "^(pytest|fastapi|httpx|requests|ruff|starlette|pydantic|prometheus[_-]client)=="'
