set -euo pipefail
umask 077

cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
job=$(mktemp -d /tmp/apparent-dev-plow-thread-trace-XXXXXX)
suffix=${job##*-}
project=plow-thread-${suffix,,}
export PLOW_LGTM_WORKDIR=$job PLOW_ETL_GRAFANA_PORT=0 PLOW_GRAFANA_TAILNET_AUTH=false PLOW_LGTM_RESTART=no
export PLOW_ETL_GRAFANA_IMAGE=${PLOW_GRAFANA_IMAGE:-$project:local} PLOW_ETL_IMAGE="$project-worker:local"
export PLOW_PG_ADMIN_FILE="$job/pg-admin" PLOW_PG_WRITER_FILE="$job/pg-writer" PLOW_PG_READER_FILE="$job/pg-reader"
export PLOW_ETL_GRAFANA_PASSWORD_FILE="$job/grafana-password" PLOW_ETL_LOKI_TENANT=plow-fixture
unset COMPOSE_PROFILES
compose() { docker compose -p "$project" -f platform/compose.yaml "$@"; }
cleanup() {
  local status=$?
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
  fi
  compose down --volumes > "$job/cleanup.log" 2>&1 || status=1
  rm -f "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" "$PLOW_ETL_GRAFANA_PASSWORD_FILE"
  printf 'Thread trace verification evidence in %s\n' "$job"
  return "$status"
}
trap cleanup EXIT

for file in "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" "$PLOW_ETL_GRAFANA_PASSWORD_FILE"; do
  openssl rand -hex 24 > "$file"
  chmod 444 "$file"
done
compose up -d --wait --wait-timeout 120 loki tempo postgres
bash load/enablement/deploy/migrate.sh -p "$project" -f platform/compose.yaml
compose up -d --build --wait --wait-timeout 120 plow-etl
compose run --rm --no-deps plow-etl-register platform/runtime/register.ts
image_args=(--build)
if [[ -n ${PLOW_GRAFANA_IMAGE:-} ]]; then image_args=(--no-build); fi
compose up -d "${image_args[@]}" --wait --wait-timeout 120 grafana-etl
loki=$(compose port loki 3100)
grafana=$(compose port grafana-etl 3000)
tempo=$(compose port tempo 3200)
restate=$(compose port restate 8080)
for address in "$loki" "$grafana" "$tempo" "$restate"; do [[ $address == 127.0.0.1:* ]]; done
for endpoint in "$loki" "$tempo"; do
  if ! curl -fs --retry 40 --retry-delay 1 --retry-max-time 45 --max-time 2 "http://$endpoint/ready" > /dev/null; then
    printf 'Telemetry endpoint %s failed its readiness check.\n' "$endpoint" >&2
    exit 1
  fi
done
admin="admin:$(cat "$job/grafana-password")"
origin="http://$grafana"
account=$(curl -fsS --max-time 10 --user "$admin" -H 'Content-Type: application/json' \
  -d '{"name":"thread-proof","role":"Viewer"}' "$origin/api/serviceaccounts" | jq -er .id)
token=$(curl -fsS --max-time 10 --user "$admin" -H 'Content-Type: application/json' \
  -d '{"name":"proof","secondsToLive":600}' "$origin/api/serviceaccounts/$account/tokens" | jq -er .key)
api() { curl -sS --fail-with-body --max-time 20 -H "Authorization: Bearer $token" "$@"; }

start=$(( (($(date +%s) - 120) / 3600 * 3600 - 20) * 1000 ))
node dashboard/enablement/thread-trace-evidence.mjs "$start" > "$job/evidence.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/evidence.json" "http://$loki/loki/api/v1/push"

cutoff=$((start + 110000))
compose exec -T plow-etl node --input-type=module - "$start" "$cutoff" <<'JS'
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readThreadTraceHours } from "./extract/loki.ts";

const [start, cutoffMs] = process.argv.slice(2).map(Number);
const ns = ms => String(BigInt(ms) * 1_000_000n);
const endpoint = { origin: process.env.PLOW_ETL_LOKI_ORIGIN, tenant: process.env.PLOW_ETL_LOKI_TENANT };
const header = { windowStartMs: cutoffMs - 48 * 3_600_000, cutoffMs, observedMs: cutoffMs };
const hours = [];
for await (const hour of readThreadTraceHours({ startNs: ns(start), endNs: ns(cutoffMs) }, endpoint)) hours.push(hour);
assert.equal(hours.length, 2);
assert.ok(hours[0].evidence.some(({record}) => record.callId === "call-local" && record.kind === "function_call"));
assert.ok(hours[1].evidence.some(({record}) => record.callId === "call-local" && record.kind === "function_call_output"));
hours[0].partial = true;
const run = (input, ...args) => spawnSync(process.execPath, ["transform/cli/main.ts", ...args], { input, encoding: "utf8" });
const batch = run(JSON.stringify({ mode: "transform-thread-traces", ...header, partial: true,
  evidence: hours.flatMap(hour => hour.evidence) }));
assert.equal(batch.status, 0, batch.stderr);
const frames = [header, ...hours].map(frame => JSON.stringify(frame)).join("\n") + "\n";
const stream = run(frames + '{"complete":true}\n', "--thread-trace-stream");
assert.equal(stream.status, 0, stream.stderr);
assert.equal(stream.stdout, batch.stdout);
const incomplete = run(frames, "--thread-trace-stream");
assert.equal(incomplete.status, 1, incomplete.stderr);
assert.equal(incomplete.stdout, "");
assert.match(incomplete.stderr, /Incomplete thread evidence stream/);
JS
jq -n --argjson cutoff "$cutoff" '{cutoffMs:$cutoff}' > "$job/roll.json"
for publication in published republished; do
  curl -fsS --max-time 80 --json @"$job/roll.json"     "http://$restate/PlowThreadTraces/roll" > "$job/$publication.json"
done
diff -u "$job/published.json" "$job/republished.json"
curl -fsS --max-time 40 --json @"$job/roll.json" "http://$restate/PlowOverview/roll" > "$job/overview.json"
db() {
  compose exec -T postgres sh -ec '
    export PGPASSWORD=$(cat /run/secrets/plow_pg_reader)
    exec psql -X -wAt -h 127.0.0.1 -d plow -U plow_dashboard -c "$1"
  ' _ "$1"
}
[[ $(db "SELECT title FROM plow_read.overview_active_threads WHERE thread_key = 'fixture:thread-selected'") == 'Verify deploy workflow' ]]
[[ $(db "SELECT unlinked_codex FROM plow_read.thread_trace_publication") == 1 ]]
[[ $(db "SELECT count(DISTINCT source) FROM plow_read.thread_trace_spans WHERE thread_key = 'fixture:thread-selected'") == 4 ]]
[[ $(db "SELECT parent, name, tool_name, tool_input FROM plow_read.thread_trace_spans WHERE evidence_id = 'call-local'") == 'run:fixture-run|Rust test|exec_command|cargo test' ]]
[[ $(db "SELECT codex.evidence_id, t3.start_ms, t3.end_ms, t3.tool_input
        FROM plow_read.thread_trace_spans t3
        JOIN plow_read.thread_trace_spans codex ON (codex.thread_key, codex.id) = (t3.thread_key, t3.parent)
        WHERE t3.evidence_id = 'command-linked' AND t3.source = 't3_history' AND codex.source = 'codex_history'") == "call-local|$((start+14000))|$((start+19000))|/bin/bash -lc \"cargo test\"" ]]
[[ $(db "SELECT parent FROM plow_read.thread_trace_spans WHERE evidence_id = 'command-ambiguous' AND source = 't3_history'") == 'run:fixture-run' ]]
compose stop loki

api "$origin/api/dashboards/uid/plow-thread-details" > "$job/dashboard.json"
jq -e '.meta.provisioned and any(.dashboard.panels[]; .type == "traces" and .datasource.uid == "plow-tempo")' "$job/dashboard.json" > /dev/null
jq -n --arg from "$start" --arg to "$((start+110000))" '{
  from:$from,to:$to,queries:[{refId:"A",view:"threadTrace",threadId:"fixture:thread-selected",
    datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}}]
}' > "$job/lookup.json"
for name in first replay; do
  api -H 'Content-Type: application/json' --data-binary @"$job/lookup.json" "$origin/api/ds/query" > "$job/$name.json"
done
id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/first.json")
[[ $(jq -er '.results.A.frames[0].data.values[0][0]' "$job/replay.json") == "$id" ]]
curl -fsS --max-time 10 "http://$tempo/api/traces/$id" > "$job/tempo.json"
node dashboard/enablement/thread-trace/tempo.mjs "$start" "$job/tempo.json" > /dev/null

jq -n --arg id "$id" '{from:"0",to:"0",queries:[{
  refId:"A",queryType:"traceId",query:$id,datasource:{type:"tempo",uid:"plow-tempo"}}]}' > "$job/grafana-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/grafana-query.json" "$origin/api/ds/query" > "$job/grafana-tempo.json"
jq -e '.results.A.status == 200 and (.results.A.frames | length > 0)' "$job/grafana-tempo.json" > /dev/null
jq --arg from "$((start+54000))" --arg to "$((start+55000))" '.from=$from | .to=$to' "$job/lookup.json" > "$job/narrow.json"
api -H 'Content-Type: application/json' --data-binary @"$job/narrow.json" "$origin/api/ds/query" > "$job/narrow-result.json"
narrow_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/narrow-result.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$narrow_id" > "$job/narrow-tempo.json"
jq -e '
  [.batches[].scopeSpans[].spans[]] as $spans |
  def rows($id): [$spans[] | select(any(.attributes[]; .key == "plow.evidence.id" and .value.stringValue == $id))];
  rows("command-digest") as $command | rows("call-digest") as $call | rows("fixture:fixture-run") as $run |
  ([$command, $call, $run] | all(length == 1))
  and ($command[0].parentSpanId == $call[0].spanId and $call[0].parentSpanId == $run[0].spanId)
  and ($call[0].endTimeUnixNano | tonumber) < ($command[0].endTimeUnixNano | tonumber)
  and (rows("call-local") | length == 0)
' "$job/narrow-tempo.json" > /dev/null
jq '.queries[0].threadId = "fixture:missing"' "$job/lookup.json" > "$job/empty.json"
status=$(curl -sS --max-time 20 -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
  --data-binary @"$job/empty.json" -o "$job/empty-result.json" -w '%{http_code}' "$origin/api/ds/query")
[[ $status == 400 || $status == 404 ]]
jq -e '.results.A.error | contains("No measured spans")' "$job/empty-result.json" > /dev/null

printf 'Verified Codex calls, linked and unmatched T3 commands, and GitHub Actions spans in PostgreSQL and one native Tempo waterfall.\n'
