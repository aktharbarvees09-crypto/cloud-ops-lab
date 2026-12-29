#!/usr/bin/env bash
# check_ingest.sh - is the log pipeline itself healthy? A monitoring check (Nagios/Zabbix exit codes).
#   ./check_ingest.sh -i 'nginx-*' -i 'linux-*'      # CRITICAL if an index got no logs in the last 15 minutes
#   ./check_ingest.sh -i 'nginx-*' -m 5               # tighter: 5 minutes
# Also WARNING when lines failed to parse in the last hour (they are kept in unparsed-*).
# Uses ES_URL (default http://localhost:9200) and the elastic password from .env.
# Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
es=${ES_URL:-http://localhost:9200}
minutes=15 indices=()
while getopts "i:m:h" opt; do
  case $opt in
    i) indices+=("$OPTARG") ;;
    m) minutes=$OPTARG ;;
    h) sed -n '2,7p' "$0"; exit 0 ;;
    *) sed -n '2,7p' "$0"; exit 3 ;;
  esac
done
[ "${#indices[@]}" -gt 0 ] && [[ $minutes =~ ^[1-9][0-9]*$ ]] || { echo "UNKNOWN - give at least one index (-i) and whole minutes (-m)"; exit 3; }
# shellcheck source=/dev/null
if [ -z "${ELASTIC_PASSWORD:-}" ] && [ -f "$here/.env" ]; then set -a; . "$here/.env"; set +a; fi

recent() {  # index pattern, time range -> number of documents, or "error"
  curl -s -m 10 -u "elastic:${ELASTIC_PASSWORD:-}" -H 'Content-Type: application/json' "$es/$1/_count" \
    -d "{\"query\": {\"range\": {\"@timestamp\": {\"gte\": \"$2\"}}}}" \
    | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["count"])
except Exception: print("error")'
}

status=0 lines=()
for idx in "${indices[@]}"; do
  n=$(recent "$idx" "now-${minutes}m")
  if [ "$n" = error ]; then lines+=("UNKNOWN - cannot query $idx at $es"); [ "$status" -lt 3 ] && status=3
  elif [ "$n" -eq 0 ]; then lines+=("CRITICAL - no logs in $idx for $minutes minutes: check Filebeat and Logstash"); status=2
  else lines+=("OK - $idx: $n logs in the last $minutes minutes"); fi
done
bad=$(recent 'unparsed-*' 'now-1h')
if [[ $bad =~ ^[0-9]+$ ]] && [ "$bad" -gt 0 ]; then
  lines+=("WARNING - $bad line(s) failed to parse in the last hour: see unparsed-* in Kibana")
  [ "$status" -eq 0 ] && status=1
fi

case $status in
  0) echo "OK - log pipeline healthy" ;;
  1) echo "WARNING - logs arriving, but some failed to parse" ;;
  2) echo "CRITICAL - logs have stopped arriving" ;;
  3) echo "UNKNOWN - Elasticsearch did not answer" ;;
esac
printf '%s\n' "${lines[@]}"
exit "$status"
