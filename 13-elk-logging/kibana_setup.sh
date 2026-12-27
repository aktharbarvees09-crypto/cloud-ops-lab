#!/usr/bin/env bash
# kibana_setup.sh - import the dashboard and create the error-spike alert. Safe to run again.
#   ./kibana_setup.sh            # alert when more than 10 server errors (5xx) arrive within 1 minute
#   ./kibana_setup.sh -t 25      # different threshold
# Uses KIBANA_URL (default http://localhost:5601) and the elastic password from .env.
# The alert writes a document to the lab-alerts index; swap the connector for email, Slack or Teams.
# Exit codes: 0 done, 2 failed, 3 usage error.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
kibana=${KIBANA_URL:-http://localhost:5601}
threshold=10
while getopts "t:h" opt; do
  case $opt in
    t) threshold=$OPTARG ;;
    h) sed -n '2,7p' "$0"; exit 0 ;;
    *) sed -n '2,7p' "$0"; exit 3 ;;
  esac
done
[[ $threshold =~ ^[1-9][0-9]*$ ]] || { echo "UNKNOWN - -t must be a positive number"; exit 3; }
# shellcheck source=/dev/null
if [ -z "${ELASTIC_PASSWORD:-}" ] && [ -f "$here/.env" ]; then set -a; . "$here/.env"; set +a; fi
[ -n "${ELASTIC_PASSWORD:-}" ] || { echo "UNKNOWN - ELASTIC_PASSWORD is not set and there is no .env"; exit 3; }

out=$(mktemp); trap 'rm -f "$out"' EXIT
fail() { echo "FAILED - $*: $(head -c 400 "$out")"; exit 2; }
kb() { curl -s -o "$out" -w '%{http_code}' -u "elastic:$ELASTIC_PASSWORD" -H 'kbn-xsrf: lab13' "$@"; }

# 1. Data views, saved searches and the dashboard
code=$(kb -X POST "$kibana/api/saved_objects/_import?overwrite=true" -F "file=@$here/kibana/lab13-dashboard.ndjson")
[ "$code" = 200 ] || fail "dashboard import returned HTTP $code"
python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if r.get("success") else 1)' "$out" \
  || fail "dashboard import reported errors"
echo "ok  dashboard 'Lab 13 - Web and Linux logs' imported"

# 2. Connector: where alerts go (here an index, so the test can read them back)
code=$(kb "$kibana/api/actions/connector/lab-alerts-index")
if [ "$code" != 200 ]; then
  code=$(kb -X POST "$kibana/api/actions/connector/lab-alerts-index" -H 'Content-Type: application/json' \
    -d '{"name": "Lab alerts index", "connector_type_id": ".index", "config": {"index": "lab-alerts", "refresh": true}}')
  [ "$code" = 200 ] || fail "creating the connector returned HTTP $code"
fi
echo "ok  connector 'Lab alerts index'"

# 3. Rule: count 5xx responses in the last minute, every 10 seconds (recreated so the threshold is current)
kb -X DELETE "$kibana/api/alerting/rule/lab13-error-spike" > /dev/null
rule=$(cat << JSON
{
  "name": "Nginx 5xx error spike",
  "rule_type_id": ".es-query",
  "consumer": "stackAlerts",
  "schedule": {"interval": "10s"},
  "params": {
    "searchType": "esQuery",
    "index": ["nginx-*"],
    "timeField": "@timestamp",
    "esQuery": "{\"query\": {\"range\": {\"http.response.status_code\": {\"gte\": 500}}}}",
    "size": 0,
    "timeWindowSize": 1,
    "timeWindowUnit": "m",
    "threshold": [$threshold],
    "thresholdComparator": ">"
  },
  "actions": [{
    "group": "query matched",
    "id": "lab-alerts-index",
    "params": {"documents": [{"rule": "{{rule.name}}", "errors_last_minute": "{{context.value}}", "fired_at": "{{context.date}}"}]},
    "frequency": {"summary": false, "notify_when": "onActiveAlert", "throttle": null}
  }]
}
JSON
)
code=$(kb -X POST "$kibana/api/alerting/rule/lab13-error-spike" -H 'Content-Type: application/json' -d "$rule")
[ "$code" = 200 ] || fail "creating the alert rule returned HTTP $code"
echo "ok  alert 'Nginx 5xx error spike': more than $threshold server errors in 1 minute, checked every 10 seconds"
echo "OK - Kibana is set up: open $kibana/app/dashboards"
