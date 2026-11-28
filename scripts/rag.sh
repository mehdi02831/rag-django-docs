#!/usr/bin/env bash
# Usage: scripts/rag.sh start|stop|status|wait
set -euo pipefail
cd "$(dirname "$0")/.."
PORT=8000

wait_ready() {
  local t0=$SECONDS
  for _ in $(seq 1 90); do
    if curl -fs -m 3 "http://127.0.0.1:$PORT/ready" | grep -q true; then
      echo "ready after $((SECONDS - t0))s"; return 0
    fi
    sleep 2
  done
  echo "NOT ready after $((SECONDS - t0))s"; return 1
}

status() {
  docker compose ps
  printf 'health: '; curl -s -m 3 "http://127.0.0.1:$PORT/health" || printf 'unreachable'; echo
  printf 'ready:  '; curl -s -m 5 "http://127.0.0.1:$PORT/ready"  || printf 'unreachable'; echo
}

case "${1:-}" in
  start)
    for f in data/index/emb.npy data/index/chunks.jsonl; do
      [ -s "$f" ] || { echo "missing $f: build the index first (docs/runbook.md, section 2)"; exit 1; }
    done
    docker compose up -d; wait_ready ;;
  stop)   docker compose stop ;;
  status) status ;;
  wait)   wait_ready ;;
  *) echo "usage: $0 start|stop|status|wait"; exit 2 ;;
esac
