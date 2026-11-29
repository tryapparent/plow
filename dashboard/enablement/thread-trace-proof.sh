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

start=$(( $(date +%s) * 1000 - 120000 ))
node --input-type=module - "$start" > "$job/evidence.json" <<'JS'
const start = Number(process.argv[2]);
const thread = 'fixture:thread-selected';
const ci = { repository: 'fixture/repo', runId: '72', attempt: '2', headSha: 'a'.repeat(40) };
const attempt = { ...ci, kind: 'github_actions_attempt', eventId: 'attempt', prNumber: '78', createdMs: start + 10_000,
  executionStartedMs: start + 20_000, executionCompletedMs: start + 100_000, timestampMs: start + 100_000 };
const job = { ...ci, kind: 'github_actions_job', eventId: 'job', jobId: '733', jobName: 'Test and build',
  createdMs: start + 22_000, startedMs: start + 30_000, completedMs: start + 90_000, timestampMs: start + 90_000 };
const step = { ...ci, kind: 'github_actions_step', eventId: 'step', jobId: '733', stepNumber: 2, program: 'cargo', action: 'build',
  startedMs: start + 31_000, completedMs: start + 60_000, timestampMs: start + 60_000, conclusion: 'failure' };
const op = { kind: 'operation', eventId: 'command-a', threadId: thread, t3RunId: 'fixture-run',
  operation: 'command_execution', startedMs: start + 14_000, completedMs: start + 55_000, timestampMs: start + 55_000 };
const t3 = [
  { kind: 't3_activity_run', eventId: 'fixture:fixture-run', threadKey: thread, timestampMs: start + 70_000,
    run: { id: 'fixture-run', threadId: 'thread-selected', sessionId: 'fixture-session', status: 'completed',
      requestedMs: start + 1_000, startedMs: start + 7_000, completedMs: start + 70_000 } },
  op, { ...op, eventId: 'command-b', startedMs: start + 20_000, completedMs: start + 48_000, timestampMs: start + 48_000 },
  { ...op, eventId: 'command-incomplete', completedMs: null, timestampMs: start + 14_000 },
  { ...op, eventId: 'command-unrelated', threadId: 'fixture:other-thread' },
  { kind: 't3_pr_link', eventId: 'link', repository: ci.repository, prNumber: '78', threadId: thread,
    timestampMs: start + 15_000 },
  { kind: 't3_pr_link', eventId: 'shared-a', repository: ci.repository, prNumber: '83', threadId: thread,
    timestampMs: start + 15_000 },
  { kind: 't3_pr_link', eventId: 'shared-b', repository: ci.repository, prNumber: '83', threadId: 'fixture:other-thread',
    timestampMs: start + 15_000 },
];
const run = (n, requested, started, completed) => ({
  kind: 't3_activity_run', eventId: 'fixture:run-' + n, threadKey: thread, timestampMs: start + completed,
  run: { id: 'run-' + n, status: 'completed', requestedMs: start + requested, startedMs: start + started, completedMs: start + completed },
});
const trigger = (n, kind, time) => ({ kind, eventId: 'trigger-' + n + '-' + time, threadKey: thread,
  t3RunId: 'run-' + n, timestampMs: start + time, startedMs: start + time });
t3.push(run(2, 76_000, 78_000, 84_000), run(3, 85_000, 87_000, 92_000), run(4, 96_000, 97_000, 100_000),
  trigger(2, 't3_human_input', 76_000), trigger(3, 't3_notification', 85_000), trigger(4, 't3_human_input', 98_000));
const github = [attempt, job, step, step,
  { ...step, headSha: 'b'.repeat(40), eventId: 'other-head', stepNumber: 3 },
  { ...attempt, eventId: 'other-attempt', attempt: '1', prNumber: null },
  { ...attempt, eventId: 'shared-attempt', runId: '81', prNumber: '83' },
  { ...job, eventId: 'other-job', attempt: '1', jobId: '734' }];
const codex = [
  {kind: 'function_call', eventId: 'codex-start', sessionId: 'fixture-session', callId: 'call-local', timestampMs: start + 12_000},
  {kind: 'function_call_output', eventId: 'codex-end', sessionId: 'fixture-session', callId: 'call-local', timestampMs: start + 30_000},
  {kind: 'function_call', eventId: 'unlinked-start', sessionId: 'different-session', callId: 'call-unlinked', timestampMs: start + 12_000},
  {kind: 'function_call_output', eventId: 'unlinked-end', sessionId: 'different-session', callId: 'call-unlinked', timestampMs: start + 30_000},
];
const observations = [{ kind: 't3_thread_observation', schemaVersion: 2, eventId: 'thread-title',
  threadKey: thread, title: 'Verify deploy workflow', observedMs: start + 105_000, timestampMs: start + 105_000, status: 'running',
  activeRunId: 'fixture-follow-up', activityRunStatus: 'running', activityRunStartedMs: start + 103_000 }];
const stream = (source, rows) => ({stream: {plow_source: source},
  values: rows.sort((a,b) => a.timestampMs - b.timestampMs).map(row => [String(BigInt(row.timestampMs) * 1000000n), JSON.stringify(row)])});
console.log(JSON.stringify({streams: [stream('t3_history', t3), stream('github_history', github), stream('codex_history', codex),
  stream('t3_thread_observation', observations)]}));
JS
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/evidence.json" "http://$loki/loki/api/v1/push"

cutoff=$((start + 110000))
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
[[ $(db "SELECT count(DISTINCT source) FROM plow_read.thread_trace_spans WHERE thread_key = 'fixture:thread-selected'") == 3 ]]
[[ $(db "SELECT parent FROM plow_read.thread_trace_spans WHERE evidence_id = 'call-local'") == run:fixture-run ]]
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
jq -e --argjson start "$start" '
  [.batches[].scopeSpans[].spans[]] as $spans |
  def one($prefix): first($spans[] | select(.name | startswith($prefix)));
  (first($spans[] | select(.name == "Agent run" and any(.attributes[]; .value.stringValue == "fixture:fixture-run"))).spanId) as $run | (one("CI attempt 2").spanId) as $attempt |
  (one("CI job · Test and build").spanId) as $job | one("CI step 2") as $step |
  [$spans[] | select(.name == "Command execution")] as $commands |
  ([.batches[].resource.attributes[] | select(.key == "service.name").value.stringValue] | sort == ["Codex","GitHub Actions","T3"])
  and ($commands | length == 2 and all(.parentSpanId == $run))
  and ([$spans[] | select(.name == "Codex tool call")] | length == 1 and .[0].parentSpanId == $run)
  and (one("Codex tool call").startTimeUnixNano | tonumber) == (($start+12000)*1000000)
  and (one("Codex tool call").endTimeUnixNano | tonumber) == (($start+30000)*1000000)
  and one("CI job · Test and build").parentSpanId == $attempt and $step.parentSpanId == $job
  and $step.name == "CI step 2 · Rust build"
  and ($step.startTimeUnixNano | tonumber) == (($start+31000)*1000000)
  and ($step.endTimeUnixNano | tonumber) == (($start+60000)*1000000)
  and (one("Agent run ended").startTimeUnixNano == one("Agent run ended").endTimeUnixNano)
  and ([$spans[] | select(.name == "Human input")] | length == 2 and all(.startTimeUnixNano == .endTimeUnixNano))
  and (one("Idle until human input").startTimeUnixNano | tonumber) == (($start+70000)*1000000)
  and (one("Idle until human input").endTimeUnixNano | tonumber) == (($start+76000)*1000000)
  and (one("Idle until T3 notification").endTimeUnixNano | tonumber) == (($start+85000)*1000000)
  and (one("Between runs · trigger unknown").endTimeUnixNano | tonumber) == (($start+96000)*1000000)
  and ($step.attributes | any(.key == "plow.source.url" and (.value.stringValue | endswith("/job/733#step:2:1"))))
  and (one("Thread ").attributes | any(.key == "plow.evidence.unknown_timing" and .value.stringValue == "1"))
  and ($spans | all(.name | test("CI step 3|CI attempt 1|734|#81") | not))
' "$job/tempo.json" > /dev/null

jq -n --arg id "$id" '{from:"0",to:"0",queries:[{
  refId:"A",queryType:"traceId",query:$id,datasource:{type:"tempo",uid:"plow-tempo"}}]}' > "$job/grafana-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/grafana-query.json" "$origin/api/ds/query" > "$job/grafana-tempo.json"
jq -e '.results.A.status == 200 and (.results.A.frames | length > 0)' "$job/grafana-tempo.json" > /dev/null
jq '.queries[0].threadId = "fixture:missing"' "$job/lookup.json" > "$job/empty.json"
status=$(curl -sS --max-time 20 -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
  --data-binary @"$job/empty.json" -o "$job/empty-result.json" -w '%{http_code}' "$origin/api/ds/query")
[[ $status == 400 || $status == 404 ]]
jq -e '.results.A.error | contains("No measured spans")' "$job/empty-result.json" > /dev/null

printf 'Verified a PostgreSQL publication and one native Tempo waterfall with T3 command, Codex tool call, and linked GitHub Actions spans.\n'
