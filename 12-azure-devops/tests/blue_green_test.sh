#!/usr/bin/env bash
# Blue-green test with real containers:
#   1. version 1 goes live on blue
#   2. version 2 is released to green while users keep sending requests: no request fails
#   3. a broken version 3 is refused before the switch; version 2 stays live
#   4. rollback to version 1 (still running on blue), again with no failed requests
set -euo pipefail
cd "$(dirname "$0")/.."

BG=scripts/blue_green.sh
ROUTER=http://localhost:8088
TRAFFIC=$(mktemp)
log() { printf '\n==> %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; }
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}
cleanup() { "$BG" down; }
trap cleanup EXIT

live_version() { curl -s "$ROUTER/" | python3 -c 'import json, sys; d = json.load(sys.stdin); print(d["version"], d["colour"])'; }

traffic() { # traffic <seconds>: one request every 20 ms, writes "<status> <body>" lines
  local end=$((SECONDS + $1))
  while ((SECONDS < end)); do
    printf '%s %s\n' "$(curl -s -o /tmp/lab12-body -w '%{http_code}' --max-time 2 "$ROUTER/" || echo 000)" \
      "$(cat /tmp/lab12-body 2>/dev/null)" >>"$TRAFFIC"
    sleep 0.02
  done
}

check_traffic() { # check_traffic <what>: every request answered 200
  local total failed versions
  total=$(wc -l <"$TRAFFIC")
  failed=$(grep -cv '^200 ' "$TRAFFIC" || true)
  versions=$(grep -o '"version": "[^"]*"' "$TRAFFIC" | sort | uniq -c | tr -s ' ' | tr '\n' ';')
  ((total > 50)) || fail "only $total requests were sent"
  ((failed == 0)) || fail "$1: $failed of $total requests failed"
  ok "$1: $total requests during the switch, 0 failed (seen:$versions)"
  : >"$TRAFFIC"
}

log "Build the app image"
docker build -q -t lab12-app:test app >/dev/null
ok "image lab12-app:test built"

log "1. Version 1 goes live on blue"
"$BG" up 1.0.0
[ "$(live_version)" = "1.0.0 blue" ] || fail "router does not serve 1.0.0 from blue"
ok "users get version 1.0.0 from blue"

log "2. Release version 2 to green while users keep sending requests"
traffic 12 &
pid=$!
sleep 3
"$BG" deploy 2.0.0
wait "$pid"
[ "$(live_version)" = "2.0.0 green" ] || fail "router does not serve 2.0.0 from green"
check_traffic "release 2.0.0"
docker inspect lab12-blue >/dev/null && ok "blue (1.0.0) is still running, ready for a rollback"

log "3. A broken version 3 must not go live"
if "$BG" deploy 3.0.0 --broken; then fail "the broken release was switched live"; fi
[ "$(live_version)" = "2.0.0 green" ] || fail "users lost version 2.0.0 after the failed release"
ok "the broken release was refused before the switch; users still get 2.0.0 from green"
[ "$(curl -s http://localhost:8081/ | python3 -c 'import json, sys; print(json.load(sys.stdin)["version"])')" = 1.0.0 ] ||
  fail "blue standby was not restored to 1.0.0"
ok "blue is back on 1.0.0 as the standby, so a rollback is still possible"

log "4. Roll back to version 1 while users keep sending requests"
traffic 8 &
pid=$!
sleep 2
"$BG" rollback
wait "$pid"
[ "$(live_version)" = "1.0.0 blue" ] || fail "rollback did not bring back 1.0.0 on blue"
check_traffic "rollback"
ok "users are back on 1.0.0 from blue"

echo
echo "BLUE-GREEN TEST PASSED"
