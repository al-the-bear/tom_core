#!/usr/bin/env bash
#
# Deploys the advanced sample to a local kind cluster from the production
# templates beside this script, and runs the sample's integration suites
# against the cluster.
#
#   tom_core_samples/advanced_deploy/run_kind_integration.sh [--keep]
#
# What it does, in order:
#
#  1. creates a fresh kind cluster `tom-advanced` (kind-cluster.yaml), which
#     maps the NodePorts to host ports 8080/8081 (servers) and 3307/3308
#     (databases);
#  2. builds the three server images from the Dockerfile and loads them into
#     the cluster;
#  3. creates the three Secrets the base leaves to the deployment — database
#     passwords, JWT key material and the field-encryption key — from freshly
#     generated values;
#  4. deploys k8s/overlays/kind: the production configuration (`env: prod`,
#     real keys, no demo data). Every rollout must become ready, which proves
#     the servers boot under prod against empty databases, migrate them, and
#     pass their probes; the auth and app servers must log that they hash
#     passwords and sign tokens natively (tom_core_native_crypto), and the
#     auth server must pass its token signing self-test (a probe token signed
#     natively with its key and verified); no server
#     may log that development fallbacks are permitted, every server container
#     must carry TOM_DEV_MODE=FALSE, and both HTTP servers' /ready must answer
#     200;
#  5. restarts the app server while polling it about ten times a second, and
#     fails if a request was refused: the graceful shutdown and the readiness
#     probe hand traffic over without a gap;
#  6. deploys k8s/overlays/kind-demo (`env: dev`, with
#     READY_WITH_DEVELOPMENT_FALLBACKS) and restarts the servers, which apply
#     the demo seed the suites sign in as; each server must now log that
#     development fallbacks are permitted — the signal that production lacked;
#  7. runs the cross-tier integration run and the ops live suites against the
#     cluster (`--external-stack`, `--external-databases`);
#  8. deletes the cluster, unless `--keep` is given, and always removes the
#     three images from the host, each by name (`docker rmi`, never a prune or
#     -f), and the images their tags named before this run's build; the node
#     of a kept cluster holds its own copy, and the build cache keeps the
#     layers.
#
# Requirements: docker, kind, kubectl, openssl and the Dart SDK on PATH; host
# ports 8080, 8081, 3307 and 3308 free.
set -euo pipefail
# The Docker check: the CLI not found, or its daemon not answering, said as such
# (and a docker off PATH, e.g. under a Dock-launched editor, found and used).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../basics/tom_test_support/tool/docker_check.sh"
tom_docker_check || exit 1

KEEP=0
for arg in "$@"; do
  case "$arg" in
    --keep) KEEP=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 64 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SAMPLES="$(cd "$SCRIPT_DIR/.." && pwd)"
# The build context: the directory holding core/, reflection/ and
# core_extension/, which the servers' path dependencies reach.
CONTEXT="$(cd "$SAMPLES/../.." && pwd)"
CLUSTER=tom-advanced
CONTEXT_NAME="kind-$CLUSTER"
NAMESPACE=tom-advanced
SECRETS_DIR="$(mktemp -d)"
IMAGES=()
REPLACED_IDS=()

log() { printf '\n=== %s ===\n' "$*"; }
kc() { kubectl --context "$CONTEXT_NAME" -n "$NAMESPACE" "$@"; }

# The images this run built, by name, then the ones their tags named before
# the build, by id, once nothing tags them. A plain `docker rmi` refuses an
# image a container uses, and the image then stays.
remove_images() {
  local image id
  for image in ${IMAGES[@]+"${IMAGES[@]}"}; do
    docker rmi "$image" >/dev/null 2>&1 && echo "  removed $image"
  done
  for id in ${REPLACED_IDS[@]+"${REPLACED_IDS[@]}"}; do
    [ -z "$(docker image inspect -f '{{join .RepoTags " "}}' "$id" 2>/dev/null)" ] || continue
    docker rmi "$id" >/dev/null 2>&1 && echo "  removed the image $id replaced"
  done
  return 0
}

cleanup() {
  local exit_code=$?
  set +e
  if [ "$exit_code" -ne 0 ] && kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
    log "Cluster state at failure"
    kc get pods -o wide
    for deployment in auth-server app-server ops-server; do
      echo "--- $deployment ---"
      kc logs "deployment/$deployment" --tail=60 --all-containers 2>/dev/null
    done
  fi
  rm -rf "$SECRETS_DIR"
  remove_images
  if [ "$KEEP" -eq 1 ]; then
    log "Keeping cluster $CLUSTER (kind delete cluster --name $CLUSTER)"
  else
    log "Deleting cluster $CLUSTER"
    kind delete cluster --name "$CLUSTER" >/dev/null 2>&1
  fi
}

for tool in kind kubectl openssl dart; do
  command -v "$tool" >/dev/null || { echo "$tool is not on PATH." >&2; exit 1; }
done

log "Checking host ports 8080, 8081, 3307, 3308 are free"
for port in 8080 8081 3307 3308; do
  if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    echo "Host port $port is in use; the cluster maps it." >&2
    exit 1
  fi
done

trap cleanup EXIT

# 1. A fresh cluster: the suites need databases in their seeded state.
log "Creating kind cluster $CLUSTER"
kind delete cluster --name "$CLUSTER" >/dev/null 2>&1 || true
kind create cluster --config "$SCRIPT_DIR/kind-cluster.yaml" --wait 120s

# 2. The images, built once and loaded into the node (never pulled).
build_image() {
  local name="$1" package="$2" entry="$3"
  log "Building $name:local"
  local before
  before="$(docker image inspect -f '{{.Id}}' "$name:local" 2>/dev/null || true)"
  IMAGES+=("$name:local")
  DOCKER_BUILDKIT=1 docker build \
    -f "$SCRIPT_DIR/Dockerfile" \
    --build-arg "PACKAGE=$package" \
    --build-arg "ENTRY=$entry" \
    -t "$name:local" "$CONTEXT"
  local after
  after="$(docker image inspect -f '{{.Id}}' "$name:local")"
  if [ -n "$before" ] && [ "$before" != "$after" ]; then REPLACED_IDS+=("$before"); fi
  kind load docker-image "$name:local" --name "$CLUSTER"
}
build_image advanced-auth-server advanced_auth_server bin/auth_server_start.dart
build_image advanced-app-server advanced_app_server bin/app_server_start.dart
build_image advanced-ops-server advanced_ops_server bin/ops_server_start.dart

# 3. The Secrets the base references and does not ship.
log "Creating secrets from fresh key material"
kubectl --context "$CONTEXT_NAME" apply -f "$SCRIPT_DIR/k8s/base/namespace.yaml"
password() { openssl rand -hex 16; }
AUTH_DB_PASSWORD="$(password)"
APP_DB_PASSWORD="$(password)"
# The audit trail's write-once user, created by app-db's initdb script.
AUDIT_DB_PASSWORD="$(password)"
kc create secret generic advanced-db-credentials \
  --from-literal=auth-password="$AUTH_DB_PASSWORD" \
  --from-literal=auth-root-password="$(password)" \
  --from-literal=app-password="$APP_DB_PASSWORD" \
  --from-literal=app-root-password="$(password)" \
  --from-literal=audit-password="$AUDIT_DB_PASSWORD"
# The signing pair: the auth server holds the private key, the app server
# verifies with the public one. The payload pair encrypts the access-control
# section of a token; both servers hold both halves.
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 \
  -out "$SECRETS_DIR/signing-private.pem" 2>/dev/null
openssl pkey -in "$SECRETS_DIR/signing-private.pem" -pubout \
  -out "$SECRETS_DIR/signing-public.pem"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 \
  -out "$SECRETS_DIR/payload-private.pem" 2>/dev/null
openssl pkey -in "$SECRETS_DIR/payload-private.pem" -pubout \
  -out "$SECRETS_DIR/payload-public.pem"
kc create secret generic advanced-jwt-keys \
  --from-file="$SECRETS_DIR/signing-private.pem" \
  --from-file="$SECRETS_DIR/signing-public.pem" \
  --from-file="$SECRETS_DIR/payload-private.pem" \
  --from-file="$SECRETS_DIR/payload-public.pem"
# The auth server's key-encryption key for field encryption: 32 random bytes.
kc create secret generic advanced-field-kek \
  --from-literal=kek="$(openssl rand -base64 32)"

wait_rollouts() {
  local workload
  for workload in statefulset/auth-db statefulset/app-db \
    deployment/auth-server deployment/app-server deployment/ops-server; do
    kc rollout status "$workload" --timeout=300s
  done
}

# 4. Production first: the template as it ships, on empty databases.
log "Deploying the production configuration (overlays/kind, env: prod)"
kubectl --context "$CONTEXT_NAME" apply -k "$SCRIPT_DIR/k8s/overlays/kind"
wait_rollouts

# The ops server writes its audit trail through `audit_writer`, which app-db's
# initdb script creates, and its production sink opens at start and refuses a
# credential that could rewrite the trail. Checked from both ends: the ops
# server started (a refusal stops the start), and from inside app-db the
# credential reads the trail and may neither update nor delete it.
log "Checking the audit trail's write-once credential"
for _ in $(seq 1 60); do
  kc logs deployment/ops-server 2>/dev/null | grep -q 'Advanced ops server started' && break
  sleep 2
done
if ! kc logs deployment/ops-server 2>/dev/null | grep -q 'Advanced ops server started'; then
  echo "The ops server did not start (an audit sink refusal stops it):" >&2
  kc logs deployment/ops-server --tail=40 >&2 || true
  exit 1
fi
AUDIT_PASSWORD="$(kc get secret advanced-db-credentials -o jsonpath='{.data.audit-password}' | base64 -d)"
as_audit_writer() {
  kc exec statefulset/app-db -- mariadb --skip-ssl -uaudit_writer -p"$AUDIT_PASSWORD" app_db -e "$1"
}
if ! as_audit_writer 'SELECT COUNT(*) FROM tom_audit_trail' >/dev/null; then
  echo "audit_writer cannot read tom_audit_trail." >&2
  exit 1
fi
for statement in 'UPDATE tom_audit_trail SET writer = writer WHERE 1 = 0' \
  'DELETE FROM tom_audit_trail WHERE 1 = 0'; do
  if as_audit_writer "$statement" >/dev/null 2>&1; then
    echo "audit_writer may run: $statement — the trail is not write-once." >&2
    exit 1
  fi
done
echo "  audit_writer: SELECT permitted, UPDATE and DELETE refused; ops server started"

# The auth and app servers install tom_core_native_crypto; TomServer.start
# logs which implementation hashes passwords and signs tokens. A bundle whose
# libsodium or BoringSSL did not load would still serve, at the pure-Dart cost,
# so the line is checked here.
log "Checking the servers hash and sign natively"
NATIVE_LINE='Password hashing: native; RS256/ES256 token signing: native.'
for deployment in auth-server app-server; do
  line="$(kc logs "deployment/$deployment" 2>/dev/null | grep -m1 'Password hashing:' || true)"
  echo "  $deployment: ${line:-no crypto line in the log}"
  if [[ "$line" != *"$NATIVE_LINE"* ]]; then
    echo "$deployment does not hash and sign natively." >&2
    exit 1
  fi
done

# The boot line says the native signer is installed, not that it signs: the
# auth server proves it with its own key at start (selfTestJwtSigning: a probe
# token signed natively and verified), and the app server, which only
# verifies, says so.
log "Checking the auth server signs natively with its key"
for deployment in auth-server app-server; do
  case "$deployment" in
    auth-server) expected='Token signing self-test passed: RS256, native.' ;;
    *) expected='Token signing self-test: verify only.' ;;
  esac
  line="$(kc logs "deployment/$deployment" 2>/dev/null | grep -m1 'Token signing self-test' || true)"
  echo "  $deployment: ${line:-no self-test line in the log}"
  if [[ "$line" != *"$expected"* ]]; then
    echo "$deployment did not pass the token signing self-test." >&2
    exit 1
  fi
done

# Production shows no development fallbacks: no boot line, TOM_DEV_MODE pinned
# to FALSE in every server container, and /ready answering 200.
log "Checking production shows no development fallbacks"
FALLBACK_LINE='Development fallbacks are permitted'
# The ops server binds no HTTP port and never runs TomServer.start, so it
# writes no boot line; its container is checked for the pin all the same.
for deployment in auth-server app-server ops-server; do
  if [ "$deployment" != ops-server ]; then
    # Captured first: under pipefail a `| grep -q` that matches can read as
    # a failure, which would hide the very line looked for.
    server_log="$(kc logs "deployment/$deployment" 2>/dev/null || true)"
    if [[ "$server_log" == *"$FALLBACK_LINE"* ]]; then
      echo "$deployment logs that development fallbacks are permitted under env: prod." >&2
      exit 1
    fi
  fi
  dev_mode="$(kc get "deployment/$deployment" \
    -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="TOM_DEV_MODE")].value}')"
  echo "  $deployment: no fallback line, TOM_DEV_MODE=${dev_mode:-unset}"
  if [ "$dev_mode" != "FALSE" ]; then
    echo "$deployment does not pin TOM_DEV_MODE to FALSE." >&2
    exit 1
  fi
done
for port in 8080 8081; do
  status="$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://localhost:$port/ready" || true)"
  echo "  /ready on $port: $status"
  if [ "$status" != "200" ]; then
    echo "The server on port $port is not ready under env: prod." >&2
    exit 1
  fi
done

# 5. A rolling restart must not refuse a request.
log "Restarting the app server under load"
# A poller asks /health about ten times a second for the whole restart and
# records every answer; the restart waits on its own.
POLL_LOG="$SECRETS_DIR/restart_poll.log"
(
  while :; do
    curl -s -o /dev/null -m 2 -w '%{http_code}\n' http://localhost:8080/health \
      >>"$POLL_LOG" 2>/dev/null || echo "000" >>"$POLL_LOG"
    sleep 0.1
  done
) &
POLLER=$!
kc rollout restart deployment/app-server
kc rollout status deployment/app-server --timeout=300s
# The old pods are still draining after the rollout reports done; poll on
# until they are gone.
for _ in $(seq 60); do
  [ "$(kc get pods -l app.kubernetes.io/name=app-server --no-headers | wc -l)" -le 2 ] && break
  sleep 1
done
sleep 2
kill "$POLLER"
wait "$POLLER" 2>/dev/null || true
served="$(grep -c '^200$' "$POLL_LOG" || true)"
refused="$(grep -vc '^200$' "$POLL_LOG" || true)"
echo "  $served requests served, $refused refused during the rolling restart"
if [ "$refused" -ne 0 ]; then
  grep -v '^200$' "$POLL_LOG" | sort | uniq -c
  echo "The rolling restart refused requests." >&2
  exit 1
fi

# 6. The demo seed the suites sign in as. The ConfigMap change reaches the pods
#    only through a restart.
log "Deploying the demo data (overlays/kind-demo, env: dev)"
kubectl --context "$CONTEXT_NAME" apply -k "$SCRIPT_DIR/k8s/overlays/kind-demo"
kc rollout restart deployment/auth-server deployment/app-server deployment/ops-server
wait_rollouts

# The same check, the other way round: under env: dev every server says that
# development fallbacks are permitted, so the line production lacked is the
# real signal and not a line that is never written.
log "Checking the demo deployment announces its development fallbacks"
for deployment in auth-server app-server; do
  # The restarted rollout reports done while the production pods still drain,
  # and `logs deployment/...` may pick one of them: read only the pods that are
  # not being deleted. (The listing is captured first: under pipefail,
  # `kc ... | grep -q` fails whenever grep stops reading early.)
  for _ in $(seq 60); do
    pods="$(kc get pods -l "app.kubernetes.io/name=$deployment" --no-headers)"
    [[ "$pods" == *Terminating* ]] || break
    sleep 1
  done
  for pod in $(kc get pods -l "app.kubernetes.io/name=$deployment" \
    -o go-template='{{range .items}}{{if not .metadata.deletionTimestamp}}{{.metadata.name}} {{end}}{{end}}'); do
    line="$(kc logs "$pod" 2>/dev/null | grep -m1 "$FALLBACK_LINE" || true)"
    echo "  $pod: ${line:+announced}${line:-no fallback line}"
    if [ -z "$line" ]; then
      echo "$pod does not announce its development fallbacks under env: dev." >&2
      exit 1
    fi
  done
done

# 7. The suites, against the cluster.
result=0
log "Running the cross-tier integration run against the cluster"
"$SAMPLES/advanced_client_core/tool/run_cross_tier_integration.sh" --external-stack || result=1
log "Running the ops live suites against the cluster's databases"
APP_DB_PASSWORD="$APP_DB_PASSWORD" AUTH_DB_PASSWORD="$AUTH_DB_PASSWORD" \
  AUDIT_DB_PASSWORD="$AUDIT_DB_PASSWORD" \
  "$SAMPLES/advanced_ops_server/tool/run_ops_integration.sh" --external-databases || result=1

if [ "$result" -eq 0 ]; then
  log "All suites passed against the cluster"
fi
exit "$result"
