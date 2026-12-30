#!/usr/bin/env bash
# Smoke test a deployed copy of the app: /health answers 200 and / reports the expected version.
# Used by the Azure pipeline (against the staging slot and production) and by the blue-green test.
# usage: scripts/smoke_test.sh <base-url> <expected-version>
set -euo pipefail

url=${1:?usage: smoke_test.sh <base-url> <expected-version>}
want=${2:?usage: smoke_test.sh <base-url> <expected-version>}

for attempt in 1 2 3 4 5; do
  health=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url/health" || true)
  body=$(curl -s --max-time 5 "$url/" || true)
  if [ "$health" = 200 ] && [[ $body == *"\"version\": \"$want\""* ]]; then
    echo "ok: $url is healthy and serves version $want"
    exit 0
  fi
  echo "attempt $attempt: health HTTP $health, body: ${body:-<none>}"
  sleep 3
done
echo "FAIL: $url did not become healthy with version $want" >&2
exit 1
