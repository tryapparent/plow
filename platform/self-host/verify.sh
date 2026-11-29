set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
job=$(mktemp -d /tmp/apparent-dev-plow-self-host-XXXXXX)
suffix=${job##*-}
project=plow-self-host-${suffix,,}
mkdir "$job/sessions"
compose() {
  env -i HOME="$HOME" PATH="$PATH" DOCKER_CONFIG="${DOCKER_CONFIG:-$HOME/.docker}" \
    XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" DOCKER_HOST="${DOCKER_HOST:-}" DOCKER_CONTEXT="${DOCKER_CONTEXT:-}" \
    PLOW_GRAFANA_PORT=0 PLOW_CODEX_SESSIONS="$job/sessions" \
    docker compose --env-file /dev/null -p "$project" "$@"
}
compose config --format json | jq -e '
  [.services | to_entries[] | select(.value.ports != null) | .key] == ["grafana"] and
  .services.grafana.ports[0].host_ip == "127.0.0.1"
' >/dev/null
compose --profile codex config --quiet
if [[ ${1:-} == --push ]]; then exit 0; fi

cleanup() {
  status=$?
  if (( status != 0 )); then
    compose --profile codex logs > "$job/compose.log" 2>&1 || true
    printf 'Self-host verification failed. Evidence: %s\n' "$job" >&2
  fi
  compose --profile codex down --volumes > "$job/cleanup.log" 2>&1
}
trap cleanup EXIT

compose up -d --wait --wait-timeout 180
grafana=$(compose port grafana 3000)
[[ $grafana == 127.0.0.1:* ]]
grafana_password() { compose exec -T grafana cat /credentials/grafana-admin/password; }
grafana_api() { curl -fsS --max-time 15 --user "admin:$password" "http://$grafana/api/$1" "${@:2}"; }
password=$(grafana_password)
[[ $password =~ ^[0-9a-f]{64}$ ]]
grafana_api dashboards/uid/plow-runtime-ranking > "$job/dashboard.json"

sql() {
  compose exec -T postgres sh -ec 'export PGPASSWORD=$(cat /credentials/postgres-admin/password)
    exec psql -XAtw -h 127.0.0.1 -U postgres -d plow -c "$1"' _ "$1"
}
await_sql() {
  local query=$1
  for ((attempt=0; attempt<40; attempt++)); do
    if [[ $(sql "$query") == t ]]; then return; fi
    sleep 2
  done
  return 1
}
scheduled="SELECT EXISTS (SELECT FROM plow_read.latest_snapshot)
  AND EXISTS (SELECT FROM plow_read.latest_overview)
  AND EXISTS (SELECT FROM plow_read.thread_trace_publication)"
await_sql "$scheduled"

compose --profile codex up -d --wait --wait-timeout 180 codex-live
cutoff=$(date +%s%3N)
start=$((cutoff / 1000 - 10))
end=$((start + 2))
jq -c --arg start "$(date -u -d "@$start" +%FT%TZ)" --arg end "$(date -u -d "@$end" +%FT%TZ)" '
  .timestamp = (if .payload.type == "function_call_output" then $end else $start end)
' extract/readers/fixtures/codex.jsonl > "$job/sessions/rollout-self-host.jsonl"
compose exec -T plow-etl node --input-type=module - "$cutoff" <<'JS'
import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { read } from "./extract/loki.ts";
const cutoffMs = Number(process.argv[2]);
const endpoint = { origin: process.env.PLOW_ETL_LOKI_ORIGIN, tenant: process.env.PLOW_ETL_LOKI_TENANT };
const window = { startNs: String(BigInt(cutoffMs - 30_000) * 1_000_000n), endNs: String(BigInt(cutoffMs) * 1_000_000n) };
let pair = false;
for (let attempt = 0; attempt < 60; attempt++) {
  const { evidence } = await read(window, endpoint);
  const rows = evidence.filter(({ record }) => record.callId === "fixture-call");
  if (rows.some(({ record }) => record.kind === "function_call") &&
      rows.some(({ record }) => record.kind === "function_call_output")) {
    pair = true;
    break;
  }
  await delay(2_000);
}
assert.ok(pair, "Codex tool call and result reached Loki");
const response = await fetch("http://restate:8080/PlowEtl/roll", {
  method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ cutoffMs }),
  signal: AbortSignal.timeout(45_000),
});
assert.ok(response.ok, "Restate published the ranking");
JS

rank="SELECT EXISTS (SELECT FROM plow_read.invocations WHERE source='codex_history' AND invocation_id='fixture-call' AND duration_ms=2000)"
await_sql "$rank"
jq -c --arg cutoff "$cutoff" '
  {from: ($cutoff|tonumber| .-3600000|tostring), to:$cutoff,
   queries:[.dashboard.panels[].targets[]|select(.datasource.uid=="plow-runtime-postgres")][0:1]}
' "$job/dashboard.json" > "$job/query.json"
grafana_api ds/query --json @"$job/query.json" > "$job/grafana.json"
jq -e 'any(.results[].frames[]; (.schema.fields | map(.name) | index("Measured")) as $measured |
  $measured != null and .data.values[$measured] == [1])' "$job/grafana.json"

compose --profile codex up -d --wait --wait-timeout 180
grafana=$(compose port grafana 3000)
[[ $grafana == 127.0.0.1:* ]]
if [[ $(grafana_password) != "$password" ]]; then
  printf 'Grafana credential changed on reapply\n' >&2
  exit 1
fi
grafana_api user | jq -e '.login == "admin"'
await_sql "$rank"
compose exec -T plow-etl node --input-type=module -e '
  const response = await fetch("http://restate:9070/deployments", { signal: AbortSignal.timeout(5000) });
  const { deployments } = await response.json();
  if (deployments.length !== 3) throw Error("Expected three Restate deployments after reapply");
'
printf 'Self-host verification passed. Evidence: %s\n' "$job"
