#!/usr/bin/env bash
#
# Runs the Google Cloud Storage store against a throwaway GCS emulator
# (fake-gcs-server) in a container, never against real cloud storage.
#
# test/gcs_emulator_test.dart self-skips without `TOM_GCS_EMULATOR`, so the
# default `testkit :test` run stays green everywhere; this script provides the
# emulator: it starts fsouza/fake-gcs-server on a free loopback port, waits
# until it answers, runs that suite against it and removes the container again.
#
#   tom_core_server/tool/run_gcs_tests.sh
#
# Requirements: docker and the Dart SDK on PATH.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../basics/tom_test_support/tool/docker_check.sh"
tom_docker_check || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
IMAGE="${TOM_GCS_EMULATOR_IMAGE:-fsouza/fake-gcs-server:latest}"
NAME="tom-core-server-test-gcs-$$"

log() { printf '\n=== %s ===\n' "$*"; }

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

log "Starting the GCS emulator ($IMAGE)"
docker run -d --name "$NAME" -p 127.0.0.1::4443 "$IMAGE" \
  -scheme http -backend memory >/dev/null
PORT="$(docker port "$NAME" 4443/tcp | head -n1 | sed 's/.*://')"
URL="http://127.0.0.1:$PORT"

log "Waiting for the emulator at $URL"
tries=60
until curl -fsS "$URL/storage/v1/b?project=demo" >/dev/null 2>&1; do
  tries=$((tries - 1))
  if [ "$tries" -eq 0 ]; then
    echo "The GCS emulator did not answer in time." >&2
    docker logs "$NAME" >&2 || true
    exit 1
  fi
  sleep 1
done

log "Running the GCS emulator suite"
cd "$PROJECT_DIR"
TOM_GCS_EMULATOR="$URL" dart test test/gcs_emulator_test.dart
