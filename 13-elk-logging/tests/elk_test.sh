#!/usr/bin/env bash
# elk_test.sh - start the stack, send test logs and prove they arrive parsed, then trip the alert.
# Needs Docker. Leaves the stack running so you can explore it (stop it with: docker compose down -v).
set -euo pipefail

lab=$(cd "$(dirname "$0")/.." && pwd)
cd "$lab"
[ -f .env ] || cp .env.example .env
set -a
# shellcheck source=/dev/null
. ./.env
set +a
failures=0
out=$(mktemp)
trap 'rm -f "$out"' EXIT

step() { echo; echo "### $*"; }
expect_exit() {
  local want=$1; shift
  local got=0
  "$@" > "$out" 2>&1 || got=$?
  sed 's/^/    /' "$out"
  if [ "$got" -eq "$want" ]; then echo "  ok: exit $got as expected"
  else echo "  NOT OK: expected exit $want, got $got"; failures=$((failures + 1)); fi
}
expect_output() {
  if grep -q -- "$1" "$out"; then echo "  ok: output mentions '$1'"
  else echo "  NOT OK: output does not mention '$1'"; failures=$((failures + 1)); fi
}
equals() {  # description, expected, actual
  if [ "$2" = "$3" ]; then echo "  ok: $1 = $3"
  else echo "  NOT OK: $1 is $3, expected $2"; failures=$((failures + 1)); fi
}
es() { curl -s -u "elastic:$ELASTIC_PASSWORD" -H 'Content-Type: application/json' "http://localhost:9200$1" "${@:2}"; }
count() {  # index pattern, Lucene query -> number of documents
  es "/$1/_count" -d "{\"query\": {\"query_string\": {\"query\": $(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')}}}" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin).get("count", 0))'
}
wait_until() {  # description, timeout seconds, command...
  local desc=$1 limit=$2 start; shift 2
  start=$(date +%s)
  until "$@" > /dev/null 2>&1; do
    if [ $(( $(date +%s) - start )) -ge "$limit" ]; then echo "  NOT OK: $desc (gave up after ${limit}s)"; failures=$((failures + 1)); return 1; fi
    sleep 3
  done
  echo "  ok: $desc after $(( $(date +%s) - start ))s"
}
at_least() { [ "$(count "$1" "$2")" -ge "$3" ]; }
setup_done() { [ "$(docker compose ps -a setup --format '{{.State}} {{.ExitCode}}')" = "exited 0" ]; }
logstash_ready() { grep -q '"main"' <<< "$(curl -fs localhost:9600/_node/pipelines)"; }
kibana_ready() { grep -q '"level":"available"' <<< "$(curl -fs -u "elastic:$ELASTIC_PASSWORD" localhost:5601/api/status)"; }

step "Start Elasticsearch, Logstash, Kibana, Filebeat and Nginx"
docker compose up -d --quiet-pull
wait_until "Elasticsearch is healthy" 180 es /_cluster/health?wait_for_status=yellow
wait_until "setup finished (users, templates, retention policy)" 120 setup_done
docker compose logs setup | sed -n 's/^setup-[0-9]* *| /    /p' | tail -n 3
wait_until "Logstash pipeline is running" 180 logstash_ready
wait_until "Kibana is available" 300 kibana_ready

step "Dashboard and error-spike alert"
expect_exit 0 ./kibana_setup.sh
expect_output "dashboard 'Lab 13 - Web and Linux logs' imported"
expect_exit 0 ./kibana_setup.sh            # running it again must also work
code=$(curl -s -o /dev/null -w '%{http_code}' -u "elastic:$ELASTIC_PASSWORD" localhost:5601/api/saved_objects/dashboard/lab13-dashboard)
equals "dashboard lookup HTTP status" 200 "$code"

step "Normal traffic: every line arrives and is parsed into fields"
./send_test_logs.sh normal | sed 's/^/    /'
wait_until "all 55 Nginx requests indexed" 180 at_least 'nginx-*' '*' 55
wait_until "all 5 Linux lines indexed" 120 at_least 'linux-*' '*' 5
equals "requests with status 200" 50 "$(count 'nginx-*' 'http.response.status_code:200')"
equals "requests with status 4xx (a number range, so the field is numeric)" 5 "$(count 'nginx-*' 'http.response.status_code:[400 TO 499]')"
equals "requests with a response time" 55 "$(count 'nginx-*' '_exists_:nginx.request_time')"
equals "failed SSH logins" 3 "$(count 'linux-*' 'event.outcome:failure')"
equals "accepted SSH logins" 1 "$(count 'linux-*' 'event.outcome:success')"
equals "failed logins from 203.0.113.0/24 (an IP range, so the field is an IP)" 2 "$(count 'linux-*' 'source.ip:"203.0.113.0/24"')"
equals "lines that failed to parse" 0 "$(count 'unparsed-*' '*')"
expect_exit 0 ./check_ingest.sh -i 'nginx-*' -i 'linux-*'
expect_exit 2 ./check_ingest.sh -i 'payments-*'
expect_output "no logs in payments-\*"

step "A line in an unknown format is kept in unparsed-*, not lost"
./send_test_logs.sh bad | sed 's/^/    /'
wait_until "the bad line is in unparsed-*" 120 at_least 'unparsed-*' 'tags:_grokparsefailure' 1
expect_exit 1 ./check_ingest.sh -i 'nginx-*'
expect_output "failed to parse"

step "Error spike: more than 10 server errors in a minute fires the alert"
equals "alerts before the spike" 0 "$(count 'lab-alerts*' '*')"
start=$(date +%s)
./send_test_logs.sh spike | sed 's/^/    /'
wait_until "the alert fired and wrote to lab-alerts" 180 at_least 'lab-alerts*' 'rule:"Nginx 5xx error spike"' 1
echo "    alert fired $(( $(date +%s) - start ))s after the spike started"
es '/lab-alerts*/_search?size=1' | python3 -c 'import json,sys; print("    alert document:", json.dumps(json.load(sys.stdin)["hits"]["hits"][0]["_source"]))'

echo
if [ "$failures" -eq 0 ]; then echo "ALL ELK TESTS PASSED"; else echo "$failures ELK TEST(S) FAILED"; exit 1; fi
