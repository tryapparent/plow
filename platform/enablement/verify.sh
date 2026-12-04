set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."

if [[ ${1:-} != --etl || ${PLOW_VERIFY_PREPARED_IMAGES:-} != 1 ]]; then
  if [[ ${1:-} == --push ]]; then
    bash platform/enablement/verification/etl.sh --push
  fi
  bash platform/enablement/self-host/verify.sh "$@"
  if [[ ${1:-} != --etl ]]; then
    bash platform/enablement/verification/telemetry.sh "$@"
  fi
  if [[ ${1:-} != --push ]]; then
    exec bash platform/enablement/verification/etl.sh "$@"
  fi
  exit 0
fi

# Each fixture owns its Compose project. Keep its process group separate
# so cancellation can interrupt its current command before cleanup runs.
set -m
stop_proofs() {
  trap '' INT TERM
  local pid
  while IFS= read -r pid; do
    kill -TERM -- "-$pid" 2>/dev/null || true
  done < <(jobs -p)
  wait || true
  exit "$1"
}
trap 'stop_proofs 130' INT
trap 'stop_proofs 143' TERM

bash platform/enablement/self-host/verify.sh "$@" &
self_host_pid=$!
bash platform/enablement/verification/etl.sh "$@" &
etl_pid=$!

status=0
wait -f "$self_host_pid" || status=$?
wait -f "$etl_pid" || status=$?
exit "$status"
