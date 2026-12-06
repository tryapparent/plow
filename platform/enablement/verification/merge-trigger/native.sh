set -euo pipefail
umask 077
cd "$(dirname -- "${BASH_SOURCE[0]}")/../../../.."
harness=platform/enablement/verification/merge-trigger
export PLOW_PROOF_REPO=$PWD
PLOW_PROOF_ROOT=$(mktemp -d /tmp/apparent-dev-plow-native-trigger-XXXXXX)
export PLOW_PROOF_ROOT
suffix=${PLOW_PROOF_ROOT##*-}
project=plow-native-trigger-${suffix,,}
mkdir -m 700 "$PLOW_PROOF_ROOT/state"
compose=(-f platform/legacy/telemetry.compose.yaml -f platform/runtime/restate.compose.yaml -f "$harness/native-fixture.compose.yaml")
if [[ -n ${PLOW_NATIVE_MERGE_VERIFY_SUBNET:-} ]]; then
  jq -n --arg subnet "$PLOW_NATIVE_MERGE_VERIFY_SUBNET" '{networks:{default:{ipam:{config:[{subnet:$subnet}]}}}}' > "$PLOW_PROOF_ROOT/network.json"
  compose+=(-f "$PLOW_PROOF_ROOT/network.json")
fi
stack() { docker compose -p "$project" "${compose[@]}" "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then stack logs worker restate > "$PLOW_PROOF_ROOT/stack.log" 2>&1 || true; fi
  stack down --volumes > "$PLOW_PROOF_ROOT/cleanup.log" 2>&1 || status=1
  printf 'Private native merge verification evidence: %s\n' "$PLOW_PROOF_ROOT"
  return "$status"
}
trap cleanup EXIT
node transform/cli/main.ts --compile-merge-trigger "$PLOW_PROOF_ROOT"
node --input-type=module - <<'JS'
import { buildPolicies } from "./platform/enablement/bend/compiler.ts";
await buildPolicies(process.env.PLOW_PROOF_ROOT, [
  [new URL("./extract/harness/codex/rollout.bend", import.meta.url), "collect.mjs"],
  [new URL("./extract/harness/codex/receipt.bend", import.meta.url), "codex.mjs"],
  [new URL("./extract/readers/capture.bend", import.meta.url), "capture.mjs"],
]);
JS
export PLOW_COLLECT_MODULE="$PLOW_PROOF_ROOT/collect.mjs"
export PLOW_CODEX_MODULE="$PLOW_PROOF_ROOT/codex.mjs"
export PLOW_CAPTURE_MODULE="$PLOW_PROOF_ROOT/capture.mjs"
stack up -d --wait --wait-timeout 60 loki restate worker
loki=http://$(stack port loki 3100)
admin=http://$(stack port restate 9070)
ingress=http://$(stack port restate 8080)
[[ $loki == http://127.0.0.1:* && $admin == http://127.0.0.1:* && $ingress == http://127.0.0.1:* ]]
curl -fs --retry 30 --retry-all-errors --retry-delay 1 --max-time 2 "$loki/ready" >/dev/null
node "$harness/native-fixture.mjs" "$PLOW_PROOF_ROOT" "$admin" "$ingress" "$loki"
