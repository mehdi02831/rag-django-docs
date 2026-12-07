#!/usr/bin/env bash
# AWS Emulator on demand. Usage: scripts/emulator.sh start|stop|status|env
#   start   run it in the background (127.0.0.1 only, telemetry off, stops itself after an idle timeout)
#   stop    stop it cleanly (SIGTERM)
#   status  pid, memory, health, listening address
#   env     print export lines for the AWS CLI:   eval "$(scripts/emulator.sh env)"
# State lives only in the emulator's memory: stopping it, the idle timeout or a reboot deletes every
# bucket and object. Credentials and the certificate are regenerated at every start.
set -euo pipefail

PORT=${EMULATOR_PORT:-9297}
IDLE=${EMULATOR_IDLE_TIMEOUT:-7200}
DIR="$HOME/.aws/emulator/$PORT"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/aws-emulator"
PIDFILE="$STATE/emulator-$PORT.pid"
LOG="$STATE/emulator-$PORT.log"

running() { [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }
healthy() { curl -sf -m 3 --cacert "$DIR/ca.pem" "https://127.0.0.1:$PORT/__admin/health" >/dev/null 2>&1; }

start() {
  if running; then echo "already running (pid $(cat "$PIDFILE"))"; return 0; fi
  if healthy; then echo "something already answers on port $PORT but it is not ours: stop it first"; return 1; fi
  mkdir -p "$STATE"
  : > "$LOG"
  setsid nohup aws-emulator --port "$PORT" --telemetry off --idle-timeout "$IDLE" > "$LOG" 2>&1 < /dev/null &
  echo $! > "$PIDFILE"
  for _ in $(seq 1 30); do
    if healthy; then echo "emulator up (pid $(cat "$PIDFILE")), https://127.0.0.1:$PORT, idle timeout ${IDLE}s"; return 0; fi
    if ! running; then echo "emulator exited early; log:"; tail -5 "$LOG"; rm -f "$PIDFILE"; return 1; fi
    sleep 1
  done
  echo "emulator did not become healthy in 30 s; log:"; tail -5 "$LOG"; return 1
}

stop() {
  if ! running; then echo "not running"; rm -f "$PIDFILE"; return 0; fi
  local pid; pid=$(cat "$PIDFILE")
  kill -TERM "$pid"
  for _ in $(seq 1 15); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  if kill -0 "$pid" 2>/dev/null; then echo "still running after 15 s (pid $pid)"; return 1; fi
  rm -f "$PIDFILE"
  echo "stopped; all buckets and objects are gone"
}

status() {
  if running; then
    local pid; pid=$(cat "$PIDFILE")
    echo "running, pid $pid, rss $(( $(ps -o rss= -p "$pid") / 1024 )) MiB"
    if healthy; then echo "health: ok"; else echo "health: NOT answering"; fi
    ss -tln | grep ":$PORT " || true
  else
    echo "not running"
  fi
}

env_lines() {
  cat <<ENV
export AWS_ENDPOINT_URL=https://127.0.0.1:$PORT
export AWS_SHARED_CREDENTIALS_FILE=$DIR/emulator_credentials
export AWS_CONFIG_FILE=$DIR/config
export AWS_CA_BUNDLE=$DIR/ca.pem
export AWS_EC2_METADATA_DISABLED=true
export AWS_DISABLE_HOST_PREFIX_INJECTION=true
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE
ENV
}

case "${1:-}" in
  start)  start ;;
  stop)   stop ;;
  status) status ;;
  env)    env_lines ;;
  *) echo "usage: $0 start|stop|status|env"; exit 2 ;;
esac
