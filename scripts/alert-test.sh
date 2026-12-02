#!/usr/bin/env bash
# Fault-injection test: stop Ollama on Windows, time the alert, start it again, time the recovery.
# Usage: scripts/alert-test.sh 2>&1 | tee ~/alert-test.log
set -uo pipefail
cd "$(dirname "$0")/.."

PROM=http://127.0.0.1:9090
OLLAMA=$(grep '^OLLAMA_URL=' .env | cut -d= -f2)
ALERT=OllamaUnreachable

now()   { date +%s.%N; }
since() { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.0f", b-a}'; }
over()  { awk -v a="$1" -v b="$2" -v m="$3" 'BEGIN{exit !(b-a>m)}'; }
fmt()   { if [ -n "$2" ]; then echo "$(since "$1" "$2") s"; else echo "not seen"; fi; }

alert_state() {
  curl -s -m 3 "$PROM/api/v1/alerts" | jq -r --arg n "$1" \
    '[.data.alerts[] | select(.labels.alertname==$n) | .state] | first // "inactive"'
}
probe() {
  curl -s -m 3 -G "$PROM/api/v1/query" --data-urlencode "query=probe_success{job=\"$1\"}" \
    | jq -r '.data.result[0].value[1] // "?"'
}
ollama_up() { if curl -s -m 3 -o /dev/null "$OLLAMA/api/tags"; then echo yes; else echo no; fi; }
snapshot()  { echo "ollama_reachable=$(ollama_up) ready_probe=$(probe rag-ready) health_probe=$(probe rag-health) $ALERT=$(alert_state $ALERT) ApiDown=$(alert_state ApiDown)"; }

echo "baseline: $(snapshot)"
if [ "$(probe rag-ready)" != 1 ] || [ "$(alert_state $ALERT)" != inactive ]; then
  echo "Not a clean start (ready probe must be 1 and the alert inactive). Stop."; exit 1
fi
apidown=no

read -r -p "WINDOWS STEP: quit Ollama (tray icon, Quit), then press Enter at once: " _
t0=$(now)
echo "fault marked; changes are printed with seconds since the mark"
prev=""; t_probe=""; t_pending=""; t_firing=""
while :; do
  t=$(now)
  cur=$(snapshot)
  if [ "$cur" != "$prev" ]; then echo "  +$(since "$t0" "$t")s  $cur"; fi
  prev=$cur
  if [ "$(probe rag-ready)" = 0 ] && [ -z "$t_probe" ]; then t_probe=$t; fi
  st=$(alert_state $ALERT)
  if [ "$st" = pending ] && [ -z "$t_pending" ]; then t_pending=$t; fi
  if [ "$(alert_state ApiDown)" != inactive ]; then apidown=yes; fi
  if [ "$st" = firing ]; then t_firing=$t; break; fi
  if over "$t0" "$t" 240; then echo "gave up after 240 s"; break; fi
  sleep 2
done

read -r -p "WINDOWS STEP: press Enter, THEN start Ollama within a second: " _
t1=$(now)
t_ok=""; t_gone=""
while :; do
  t=$(now)
  cur=$(snapshot)
  if [ "$cur" != "$prev" ]; then echo "  +$(since "$t1" "$t")s  $cur"; fi
  prev=$cur
  if [ "$(probe rag-ready)" = 1 ] && [ -z "$t_ok" ]; then t_ok=$t; fi
  if [ "$(alert_state ApiDown)" != inactive ]; then apidown=yes; fi
  if [ "$(alert_state $ALERT)" = inactive ] && [ "$(probe rag-ready)" = 1 ]; then t_gone=$t; break; fi
  if over "$t1" "$t" 240; then echo "gave up after 240 s"; break; fi
  sleep 2
done

echo "=== RESULT (resolution about 15 s: Prometheus scrapes every 15 s) ==="
echo "fault -> failed probe visible in Prometheus: $(fmt "$t0" "$t_probe")"
echo "fault -> alert pending:                      $(fmt "$t0" "$t_pending")"
echo "fault -> alert firing:                       $(fmt "$t0" "$t_firing")"
echo "restore -> probe succeeds again:             $(fmt "$t1" "$t_ok")"
echo "restore -> alert gone:                       $(fmt "$t1" "$t_gone")"
echo "ApiDown fired during the test (expect no):   $apidown"
echo "final: $(snapshot)"
