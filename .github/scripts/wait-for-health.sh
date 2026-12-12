#!/usr/bin/env bash
# Waits up to two minutes for the release in a container to answer /health
# with 200, as Render's probe would.
#
#   .github/scripts/wait-for-health.sh <container> [url]
set -euo pipefail

container="$1"
url="${2:-http://localhost:4000/health}"

for _ in $(seq 1 60); do
  if [ "$(docker inspect -f '{{.State.Running}}' "$container")" != "true" ]; then
    echo "::error::The container $container stopped while booting"
    exit 1
  fi
  code=$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: forka.onrender.com' "$url" || true)
  if [ "$code" = "200" ]; then
    echo "Release is up"
    exit 0
  fi
  sleep 2
done

echo "::error::The release did not answer $url within two minutes"
exit 1
