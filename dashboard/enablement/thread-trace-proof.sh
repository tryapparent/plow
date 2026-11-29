set -euo pipefail
umask 077

cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
job=$(mktemp -d /tmp/apparent-dev-plow-thread-trace-XXXXXX)
suffix=${job##*-}
project=plow-thread-${suffix,,}
export PLOW_LGTM_WORKDIR=$job PLOW_GRAFANA_PORT=0 PLOW_GRAFANA_TAILNET_AUTH=false PLOW_LGTM_RESTART=no
unset COMPOSE_PROFILES
image_args=(--no-build)
if [[ -z ${PLOW_GRAFANA_IMAGE:-} ]]; then
  export PLOW_GRAFANA_IMAGE="$project:local"
  image_args=(--build)
fi
cat > "$job/resources.yaml" <<'YAML'
services:
  grafana:
    environment: &trace_fixture
      GOMAXPROCS: "2"
  loki:
    environment: *trace_fixture
  tempo:
    environment: *trace_fixture
YAML
compose() { docker compose -p "$project" -f platform/legacy/compose.yaml -f "$job/resources.yaml" "$@"; }
cleanup() {
  local status=$?
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
    for report in first replay grafana-tempo empty-result; do
      if [[ -s "$job/$report.json" ]]; then
        jq -c --arg stage "$report" '{stage:$stage,message,queries:[.results[]? | {status,error}]}' "$job/$report.json" || true
      fi
    done
  fi
  compose down --volumes > "$job/cleanup.log" 2>&1 || status=1
  rm -f "$job/grafana-password"
  printf 'Thread trace verification evidence in %s\n' "$job"
  return "$status"
}
trap cleanup EXIT

openssl rand -hex 24 > "$job/grafana-password"
chmod 444 "$job/grafana-password"
compose up -d "${image_args[@]}" --wait --wait-timeout 120 loki tempo grafana
loki=$(compose port loki 3100)
grafana=$(compose port grafana 3000)
tempo=$(compose port tempo 3200)
[[ $loki == 127.0.0.1:* && $grafana == 127.0.0.1:* && $tempo == 127.0.0.1:* ]]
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
const github = [attempt, job, step, step,
  { ...step, headSha: 'b'.repeat(40), eventId: 'other-head', stepNumber: 3 },
  { ...attempt, eventId: 'other-attempt', attempt: '1', prNumber: null },
  { ...attempt, eventId: 'shared-attempt', runId: '81', prNumber: '83' },
  { ...job, eventId: 'other-job', attempt: '1', jobId: '734' }];
const stream = (source, rows) => ({stream: {plow_source: source},
  values: rows.sort((a,b) => a.timestampMs - b.timestampMs).map(row => [String(BigInt(row.timestampMs) * 1000000n), JSON.stringify(row)])});
console.log(JSON.stringify({streams: [stream('t3_history', t3), stream('github_history', github)]}));
JS
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/evidence.json" "http://$loki/loki/api/v1/push"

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
  (one("Agent run").spanId) as $run | (one("CI attempt 2").spanId) as $attempt |
  (one("CI job · Test and build").spanId) as $job | one("CI step 2") as $step |
  [$spans[] | select(.name == "Command execution")] as $commands |
  ([.batches[].resource.attributes[] | select(.key == "service.name").value.stringValue] | sort == ["GitHub Actions","T3"])
  and ($commands | length == 2 and all(.parentSpanId == $run))
  and one("CI job · Test and build").parentSpanId == $attempt and $step.parentSpanId == $job
  and $step.name == "CI step 2 · Rust build"
  and ($step.startTimeUnixNano | tonumber) == (($start+31000)*1000000)
  and ($step.endTimeUnixNano | tonumber) == (($start+60000)*1000000)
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

printf 'Verified one Tempo waterfall with thread commands and exact CI attempt, job and step spans.\n'
