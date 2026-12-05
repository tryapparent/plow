set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
job=$(mktemp -d /tmp/apparent-dev-plow-self-host-XXXXXX)
suffix=${job##*-}
project=plow-self-host-${suffix,,}
network=${project}_default
network_label=org.plow.self-host-fixture=$suffix
mkdir "$job/sessions"
files=(-f compose.yaml)
if [[ ${PLOW_VERIFY_PREPARED_IMAGES:-} == 1 ]]; then
  files+=(-f platform/enablement/verification/images/self-host.yaml)
fi
cat > "$job/network.yaml" <<YAML
networks:
  default:
    name: $network
    external: true
YAML
docker_cli() {
  env -i HOME="$HOME" PATH="$PATH" DOCKER_CONFIG="${DOCKER_CONFIG:-$HOME/.docker}" \
    XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" DOCKER_HOST="${DOCKER_HOST:-}" DOCKER_CONTEXT="${DOCKER_CONTEXT:-}" \
    PLOW_GRAFANA_PORT=0 PLOW_CODEX_SESSIONS="$job/sessions" \
    docker "$@"
}
compose() {
  docker_cli compose --env-file /dev/null "${files[@]}" -f "$job/network.yaml" -p "$project" "$@"
}
compose config --format json | jq -e '
  [.services | to_entries[] | select(.value.ports != null) | .key] == ["grafana"] and
  .services.grafana.ports[0].host_ip == "127.0.0.1"
' >/dev/null
compose --profile codex config --quiet
if [[ ${1:-} == --push ]]; then exit 0; fi

allocated=false
remove_network() {
  local network_id
  network_id=$(docker_cli network ls --quiet --no-trunc --filter "label=$network_label" \
    --filter "name=^$network$") || return
  if [[ -n $network_id ]]; then
    docker_cli network rm "$network_id"
  fi
}
cleanup() {
  local status=$? cleanup_status=0
  trap '' INT TERM
  if $allocated; then
    if (( status != 0 )); then
      compose --profile codex logs > "$job/compose.log" 2>&1 || true
    fi
    compose --profile codex down --volumes > "$job/cleanup.log" 2>&1 || cleanup_status=$?
  fi
  remove_network >> "$job/cleanup.log" 2>&1 || cleanup_status=$?
  if (( status != 0 || cleanup_status != 0 )); then
    printf 'Self-host verification failed. Evidence: %s\n' "$job" >&2
  fi
  if (( status != 0 )); then exit "$status"; fi
  exit "$cleanup_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

(
  trap '' INT TERM
  docker_cli network create --driver bridge --label "$network_label" "$network"
) >/dev/null
allocated=true
if [[ ${PLOW_VERIFY_PREPARED_IMAGES:-} != 1 ]]; then
  compose build plow-etl
  compose build grafana
fi
compose up -d --no-build --wait --wait-timeout 180
grafana=$(compose port grafana 3000)
[[ $grafana == 127.0.0.1:* ]]
grafana_password() { compose exec -T grafana cat /credentials/grafana-admin/password; }
grafana_api() { curl -fsS --max-time 15 --user "admin:$password" "http://$grafana/api/$1" "${@:2}"; }
password=$(grafana_password)
[[ $password =~ ^[0-9a-f]{64}$ ]]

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
scheduled="SELECT EXISTS (SELECT FROM plow_read.thread_trace_publication)
  AND EXISTS (SELECT FROM plow_read.timeline_publication)
  AND NOT EXISTS (SELECT FROM plow_read.latest_snapshot)
  AND NOT EXISTS (SELECT FROM plow_read.latest_overview)
  AND EXISTS (SELECT FROM plow_read.spend_latest)
  AND EXISTS (SELECT FROM plow_read.critical_path_summary)
  AND (SELECT count(*) FROM plow_read.pr_cycle_time) = 28"
await_sql "$scheduled"

compose --profile codex up -d --wait --wait-timeout 180 codex-live
# Live capture ignores files older than its startup clock. Container startup
# can precede the collector opening its state and scanning the empty directory.
compose exec -T codex-live node --input-type=module - <<'JS'
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
const checkpoint = join(process.env.PLOW_CAPTURE_STATE, "codex-" + process.env.PLOW_CAPTURE_SCOPE + "-live.json");
for (let attempt = 0; attempt < 60; attempt++) {
  try {
    if (JSON.parse(readFileSync(checkpoint, "utf8")).last > 0) process.exit(0);
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  await delay(1_000);
}
throw Error("Codex live collector did not complete its first scan");
JS
cutoff=$(date +%s%3N)
start=$((cutoff / 1000 - 10))
end=$((start + 2))
jq -c --arg start "$(date -u -d "@$start" +%FT%TZ)" --arg end "$(date -u -d "@$end" +%FT%TZ)" '
  .timestamp = (if .payload.type == "function_call_output" then $end else $start end)
' extract/enablement/fixtures/codex.jsonl > "$job/rollout-self-host.jsonl"
mv -- "$job/rollout-self-host.jsonl" "$job/sessions/rollout-self-host.jsonl"
cutoff=$(compose exec -T plow-etl node --input-type=module - "$cutoff" <<'JS'
import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { read } from "./extract/loki.ts";
const fixtureMs = Number(process.argv[2]);
const endpoint = { origin: process.env.PLOW_ETL_LOKI_ORIGIN, tenant: process.env.PLOW_ETL_LOKI_TENANT };
const ns = ms => String(BigInt(ms) * 1_000_000n);
const window = { startNs: ns(fixtureMs - 30_000), endNs: ns(fixtureMs) };
let request;
let result;
for (let attempt = 0; attempt < 60; attempt++) {
  const { evidence } = await read(window, endpoint);
  const rows = evidence.map(({ record }) => record).filter(record => record.callId === "fixture-call");
  request = rows.find(record => record.kind === "function_call");
  result = rows.find(record => record.kind === "function_call_output");
  if (request && result) break;
  await delay(2_000);
}
assert.ok(request && result, "Codex tool call and result reached Loki");
assert.equal(request.toolName, "exec_command");
assert.equal(request.toolInput, "cargo test [arguments omitted]");
assert.ok(!Object.hasOwn(result, "toolName") && !Object.hasOwn(result, "toolInput"));
assert.ok(!JSON.stringify([request, result]).includes("PRIVATE_FIXTURE"), "private input and output stayed out of Loki");

const sessionId = request.sessionId;
const startedMs = request.timestampMs - 1_000;
const completedMs = result.timestampMs + 1_000;
const run = { kind: "t3_activity_run", eventId: "fixture:host-run", threadKey: "fixture:host-thread",
  timestampMs: completedMs, run: { id: "host-run", sessionId, status: "completed",
    requestedMs: startedMs - 500, startedMs, completedMs } };
const observation = { kind: "t3_thread_observation", schemaVersion: 2, eventId: "fixture:host-observation",
  threadKey: run.threadKey, title: "Verify standalone setup", observedMs: completedMs, timestampMs: completedMs,
  status: "running", activeRunId: "host-run", activityRunStatus: "running", activityRunStartedMs: startedMs };
const legacy = { callId: "legacy-call", sessionId };
const previousRequest = { ...legacy, kind: "function_call", eventId: "legacy-request", timestampMs: startedMs + 50 };
const previousResult = { ...legacy, kind: "function_call_output", eventId: "legacy-result", timestampMs: startedMs + 550 };
const stream = (source, records) => ({ stream: { plow_source: source },
  values: records.map(row => [ns(row.timestampMs), JSON.stringify(row)]) });
const admitted = await fetch(new URL("/loki/api/v1/push", endpoint.origin), {
  method: "POST", headers: { "Content-Type": "application/json", "X-Scope-OrgID": endpoint.tenant },
  body: JSON.stringify({ streams: [stream("t3_history", [run]), stream("codex_history", [previousRequest, previousResult]),
    stream("t3_thread_observation", [observation])] }),
  signal: AbortSignal.timeout(10_000),
});
assert.ok(admitted.ok, "Loki admitted a session binding and timing-only legacy evidence");
const cutoffMs = Date.now();
for (const service of ["PlowThreadTraces", "PlowCriticalPath"]) {
  const response = await fetch(`http://restate:8080/${service}/roll`, {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ cutoffMs }),
    signal: AbortSignal.timeout(120_000),
  });
  assert.ok(response.ok, `${service} failed to publish with HTTP ${response.status}`);
  await response.body?.cancel();
}
process.stdout.write(String(cutoffMs));
JS
)

title="SELECT EXISTS (SELECT FROM plow_read.thread_metadata
  WHERE thread_key='fixture:host-thread' AND title='Verify standalone setup')"
trace="SELECT EXISTS (SELECT FROM plow_read.thread_trace_spans
  WHERE thread_key='fixture:host-thread' AND evidence_id='fixture-call' AND parent='run:host-run'
    AND source='codex_history' AND name='Rust test' AND end_ms-start_ms=2000
    AND tool_name='exec_command' AND tool_input='cargo test [arguments omitted]')
  AND EXISTS (SELECT FROM plow_read.thread_trace_spans
  WHERE thread_key='fixture:host-thread' AND evidence_id='legacy-call' AND parent='run:host-run'
    AND source='codex_history' AND name='Codex tool call' AND end_ms-start_ms=500
    AND tool_name='' AND tool_input='')"
await_sql "$title"
await_sql "$trace"
grafana_api dashboards/uid/plow-time-tokens > "$job/dashboard.json"
jq -e 'all(.dashboard.panels[]; .id != 13)' "$job/dashboard.json" >/dev/null
jq -nc --arg cutoff "$cutoff" --slurpfile timeline dashboard/fixtures/thread-timeline-target.json '
  {from: ($cutoff|tonumber| .-7200000|tostring), to:$cutoff,
   queries:$timeline}
' > "$job/query.json"
grafana_api ds/query --json @"$job/query.json" > "$job/grafana.json"
jq -e '.results.A.status == 200 and any(.results.A.frames[];
  (.schema.fields | map(.name) | index("Thread")) as $title |
  $title != null and (.data.values[$title] | index("Verify standalone setup") != null))' "$job/grafana.json"

deployment_ids() {
  compose exec -T plow-etl node --input-type=module -e '
    import assert from "node:assert/strict";
    const response = await fetch("http://restate:9070/deployments", { signal: AbortSignal.timeout(5000) });
    assert.ok(response.ok);
    const { deployments } = await response.json();
    const ids = deployments.map(deployment => deployment.id).sort();
    assert.equal(ids.length, 7, "Expected seven Restate deployments");
    assert.equal(new Set(ids).size, ids.length, "Expected distinct deployment IDs");
    assert.ok(ids.every(id => typeof id === "string" && id.length > 0));
    process.stdout.write(JSON.stringify(ids));
  '
}
before_deployments=$(deployment_ids)
compose --profile codex up -d --no-build --wait --wait-timeout 180
grafana=$(compose port grafana 3000)
[[ $grafana == 127.0.0.1:* ]]
if [[ $(grafana_password) != "$password" ]]; then
  printf 'Grafana credential changed on reapply\n' >&2
  exit 1
fi
grafana_api user | jq -e '.login == "admin"'
await_sql "$title"
await_sql "$trace"
await_sql "$scheduled"
[[ $(deployment_ids) == "$before_deployments" ]]
printf 'Self-host verification passed. Evidence: %s\n' "$job"
