#!/usr/bin/env bash
# Blue-green deployment on one Docker host, the same idea as App Service slot swaps:
#   two copies of the app (blue and green) and an Nginx router that sends users to the live one.
#   A new version goes to the idle colour, is health-checked and smoke-tested there,
#   and only then does the router switch to it (a graceful reload, so no request is dropped).
#   The old colour keeps running, so a rollback is one more switch.
#
# usage: scripts/blue_green.sh up <version>                 start blue with <version> behind the router
#        scripts/blue_green.sh deploy <version> [--broken]  release <version> to the idle colour and switch
#        scripts/blue_green.sh rollback                     switch back to the other colour
#        scripts/blue_green.sh status | down
set -euo pipefail

IMAGE=${IMAGE:-lab12-app:test}
ROUTER_IMAGE=${ROUTER_IMAGE:-nginx:stable-alpine}
NETWORK=lab12
STATE=${STATE_DIR:-/tmp/lab12-bluegreen}
ROUTER_PORT=8088
declare -A PORT=([blue]=8081 [green]=8082)

log() { printf '==> %s\n' "$*"; }
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}
other() { if [ "$1" = blue ]; then echo green; else echo blue; fi; }
live() { cat "$STATE/live"; }

write_router_conf() { # write_router_conf <colour>
  cat >"$STATE/nginx/default.conf" <<EOF
upstream live {
    server lab12-$1:8080;
}
server {
    listen 80;
    location / {
        proxy_pass http://live;
        proxy_set_header Host \$host;
    }
}
EOF
  echo "$1" >"$STATE/live"
}

start_colour() { # start_colour <colour> <version> [broken]
  local colour=$1 version=$2 broken=${3:-0}
  docker rm -f "lab12-$colour" >/dev/null 2>&1 || true
  docker run -d --name "lab12-$colour" --network "$NETWORK" -p "${PORT[$colour]}:8080" \
    -e APP_VERSION="$version" -e APP_COLOUR="$colour" -e APP_BROKEN="$broken" "$IMAGE" >/dev/null
  if [ "$broken" = 0 ]; then echo "$version" >"$STATE/version-$colour"; fi
}

wait_healthy() { # wait_healthy <colour>: up to 30 seconds
  for _ in $(seq 1 15); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${PORT[$1]}/health")" = 200 ]; then return 0; fi
    sleep 2
  done
  return 1
}

switch_to() { # switch_to <colour>: graceful Nginx reload, in-flight requests finish on the old colour
  write_router_conf "$1"
  docker exec lab12-router nginx -s reload >/dev/null
  log "router now sends users to $1"
}

cmd=${1:-status}
case $cmd in
up)
  version=${2:?usage: blue_green.sh up <version>}
  mkdir -p "$STATE/nginx"
  docker network inspect "$NETWORK" >/dev/null 2>&1 || docker network create "$NETWORK" >/dev/null
  start_colour blue "$version"
  wait_healthy blue || fail "blue did not become healthy"
  write_router_conf blue
  docker rm -f lab12-router >/dev/null 2>&1 || true
  docker run -d --name lab12-router --network "$NETWORK" -p "$ROUTER_PORT:80" \
    -v "$STATE/nginx:/etc/nginx/conf.d:ro" "$ROUTER_IMAGE" >/dev/null
  for _ in $(seq 1 15); do
    if curl -fs "http://localhost:$ROUTER_PORT/" >/dev/null; then break; fi
    sleep 1
  done
  log "blue is live with version $version on http://localhost:$ROUTER_PORT"
  ;;
deploy)
  version=${2:?usage: blue_green.sh deploy <version> [--broken]}
  broken=0
  if [ "${3:-}" = --broken ]; then broken=1; fi
  current=$(live)
  idle=$(other "$current")
  log "releasing version $version to the idle colour ($idle); $current stays live"
  standby=$(cat "$STATE/version-$idle" 2>/dev/null || true)
  start_colour "$idle" "$version" "$broken"
  if ! wait_healthy "$idle"; then
    docker logs --tail 5 "lab12-$idle" 2>&1 | sed 's/^/  idle: /' || true
    if [ -n "$standby" ]; then
      start_colour "$idle" "$standby" # keep the previous good version ready for a rollback
      if wait_healthy "$idle"; then log "$idle is back on $standby, ready for a rollback"; fi
    else
      docker rm -f "lab12-$idle" >/dev/null
    fi
    fail "version $version is not healthy on $idle; not switching, $current stays live"
  fi
  "$(dirname "$0")/smoke_test.sh" "http://localhost:${PORT[$idle]}" "$version"
  switch_to "$idle"
  ;;
rollback)
  current=$(live)
  previous=$(other "$current")
  docker inspect "lab12-$previous" >/dev/null 2>&1 || fail "no $previous copy is running to roll back to"
  wait_healthy "$previous" || fail "$previous is not healthy; cannot roll back to it"
  switch_to "$previous"
  ;;
status)
  echo "live colour: $(live) (blue: $(cat "$STATE/version-blue" 2>/dev/null), green: $(cat "$STATE/version-green" 2>/dev/null))"
  curl -s "http://localhost:$ROUTER_PORT/" && echo
  ;;
down)
  docker rm -f lab12-router lab12-blue lab12-green >/dev/null 2>&1 || true
  docker network rm "$NETWORK" >/dev/null 2>&1 || true
  rm -rf "$STATE"
  ;;
*) fail "unknown command: $cmd" ;;
esac
