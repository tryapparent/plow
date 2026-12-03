set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
npm ci --prefix dashboard/access --ignore-scripts

if [[ ${PLOW_VERIFY_PREPARED_IMAGES:-} != 1 ]]; then
  bash dashboard/access/enablement/check.sh
  bash dashboard/enablement/thread-trace-proof.sh
  exit 0
fi

# Each proof owns its Compose project. Give each a process group so cancellation
# can stop its current command and leave its shell to clean up that project.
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

bash dashboard/access/enablement/check.sh &
access_pid=$!
bash dashboard/enablement/thread-trace-proof.sh &
trace_pid=$!

status=0
wait -f "$access_pid" || status=$?
wait -f "$trace_pid" || status=$?
exit "$status"
