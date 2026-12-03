set -Eeuo pipefail
umask 077
trap 'printf "Thread trace verification failed at %s:%s\n" "${BASH_SOURCE[0]}" "$LINENO" >&2' ERR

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
  rm -f "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" "$PLOW_ETL_GRAFANA_PASSWORD_FILE" "$job/mcp-token"
  printf 'Thread trace verification evidence in %s\n' "$job"
  return "$status"
}
trap cleanup EXIT

source dashboard/enablement/thread-trace/fixtures/start.sh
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
source dashboard/enablement/thread-trace/coverage/verify.sh

jq -n --argjson cutoff "$cutoff" '{cutoffMs:$cutoff}' > "$job/roll.json"
for publication in published republished; do
  curl -fsS --max-time 80 --json @"$job/roll.json"     "http://$restate/PlowThreadTraces/roll" > "$job/$publication.json"
done
diff -u "$job/published.json" "$job/republished.json"
api "$origin/api/dashboards/uid/plow-thread-details" > "$job/dashboard.json"
for read_run in file-reads other-file-run; do
  jq --arg run "fixture:file-reads|run:$read_run" --arg from "$start" --arg to "$cutoff" '
    (.dashboard.panels[] | select(.id == 6) | .targets[0]) as $target |
    {from:$from,to:$to,queries:[$target | .rawSql |= (
      split("${thread:sqlstring}") | join("\u0027fixture:file-reads\u0027")
      | split("${run:sqlstring}") | join("\u0027" + $run + "\u0027"))]}
  ' "$job/dashboard.json" > "$job/reads-$read_run-query.json"
  api --json @"$job/reads-$read_run-query.json" "$origin/api/ds/query" > "$job/reads-$read_run.json"
done
jq -e --argjson start "$start" '
  .results.A.frames[0].data.values == [["build/Dockerfile"], [3], [$start + 9999], [$start + 11001]]
' "$job/reads-file-reads.json" > /dev/null
jq -e '
  .results.A.status == 200 and ((.results.A.frames // []) | all(.data.values | all(length == 0)))
' "$job/reads-other-file-run.json" > /dev/null

jq --arg from "$((start+9999))" --arg to "$((start+11001))" '
  (.dashboard.templating.list[] | select(.name == "thread")) as $picker |
  {from:$from,to:$to,queries:[{refId:"A",datasource:$picker.datasource,format:"table",rawQuery:true,
    rawSql:($picker.query | split("${run:sqlstring}") | join("\u0027fixture:file-reads|run:file-reads\u0027"))}]}
' "$job/dashboard.json" > "$job/reads-thread-picker-query.json"
api --json @"$job/reads-thread-picker-query.json" "$origin/api/ds/query" > "$job/reads-thread-picker.json"
jq -e '.results.A.frames[0].data.values == [["fixture:file-reads"], ["fixture:file-reads"]]' \
  "$job/reads-thread-picker.json" > /dev/null

api "$origin/api/dashboards/uid/plow-ci-file-revisits" > "$job/revisit-dashboard.json"
jq -e --arg from "$start" --arg to "$cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id == 2) | .targets[0]]}
' "$job/revisit-dashboard.json" > "$job/revisit-query.json"
api --json @"$job/revisit-query.json" "$origin/api/ds/query" > "$job/revisit-result.json"
jq -e --argjson start "$start" '
  .results.A.frames[0].data.values ==
  [["build/Dockerfile"], [2], [2], [3], ["fixture:file-revisit-independent"],
   ["fixture:file-revisit-independent|run:file-revisit-independent"], [$start - 274000], [$start + 327000]]
' "$job/revisit-result.json" > /dev/null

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
[[ $(db "SELECT parent, name, end_ms-start_ms, tool_name, tool_input, classification
        FROM plow_read.thread_trace_spans WHERE evidence_id = 'call-digest'") == 'run:fixture-run|exec|37|exec||' ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans WHERE evidence_id LIKE 'call-no-%-clock'") == 0 ]]
[[ $(db "SELECT unknown FROM plow_read.thread_trace_threads WHERE thread_key = 'fixture:thread-selected'") == 2 ]]
[[ $(db "SELECT string_agg(DISTINCT classification, ',' ORDER BY classification)
        FROM plow_read.thread_trace_spans WHERE evidence_id = 'command-linked'") == 'Rust test' ]]
[[ $(db "SELECT string_agg((end_ms-start_ms) || ':' || classification, ',' ORDER BY classification)
        FROM plow_read.thread_trace_spans WHERE parent = 'operation:command-sequential'") == '4000:Rust build,4000:Rust test' ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans
        WHERE parent = 'operation:command-parallel' AND status = 'estimated_parallel'
          AND classification IN ('File inspection', 'Rust test', 'Rust build') AND end_ms-start_ms = 4000") == 2 ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans command
        JOIN plow_read.thread_trace_spans call ON (call.thread_key, call.id) = (command.thread_key, command.parent)
        WHERE command.source = 't3_history' AND command.evidence_id IN ('command-digest', 'command-digest-second')
          AND call.evidence_id = 'call-digest' AND command.start_ms < call.end_ms AND command.end_ms > call.end_ms") == 2 ]]
[[ $(db "WITH ordered AS (
  SELECT thread_key, classification, start_ms, end_ms,
         lag(end_ms) OVER (PARTITION BY thread_key ORDER BY start_ms) AS prior_end,
         lag(classification) OVER (PARTITION BY thread_key ORDER BY start_ms) AS prior_class
  FROM plow_read.thread_critical_path
), bounds AS (
  SELECT thread_key, min(start_ms) AS start_ms, max(end_ms) AS end_ms FROM plow_read.thread_trace_spans
  WHERE activity_classification <> 'running'
    AND (source NOT IN ('t3_history', 'transform') OR id NOT LIKE 'operation:%')
  GROUP BY thread_key HAVING min(start_ms) < max(end_ms)
), path AS (
  SELECT thread_key, min(start_ms) AS start_ms, max(end_ms) AS end_ms
  FROM ordered GROUP BY thread_key
)
SELECT EXISTS (SELECT FROM ordered WHERE classification = 'unlabeled')
  AND EXISTS (SELECT FROM ordered WHERE classification <> 'unlabeled')
  AND NOT EXISTS (SELECT FROM ordered WHERE classification IN ('File inspection', 'Rust test', 'Rust build'))
  AND NOT EXISTS (SELECT FROM ordered WHERE prior_end IS NOT NULL
                  AND (prior_end <> start_ms OR prior_class = classification))
  AND NOT EXISTS (SELECT FROM bounds FULL JOIN path USING (thread_key, start_ms, end_ms) WHERE bounds.thread_key IS NULL OR path.thread_key IS NULL)") == t ]]
[[ $(db "SELECT classification, start_ms - $start, end_ms - $start FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:critical-a' ORDER BY start_ms") == $'command_execution|8000|30000\nmodel_call|30000|38000' ]]
[[ $(db "SELECT classification, start_ms - $start, end_ms - $start FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:critical-b' ORDER BY start_ms") == $'unlabeled|8000|12000\ncommand_execution|12000|29000' ]]
[[ $(db "SELECT classification, sum(least(end_ms, $((start+27000))) - greatest(start_ms, $((start+11000))))
         FROM plow_read.thread_critical_path
         WHERE thread_key IN ('fixture:critical-a','fixture:critical-b')
           AND end_ms > $((start+11000)) AND start_ms < $((start+27000))
         GROUP BY classification ORDER BY classification") == $'command_execution|31000\nunlabeled|1000' ]]
trace_checks=dashboard/enablement/thread-trace
source "$trace_checks/path-proof.sh"
source "$trace_checks/ci-wait.sh"
curl -fsS --max-time 120 --json @"$job/roll.json" \
  "http://$restate/PlowCriticalPath/roll" > "$job/published-timeline.json"
source "$trace_checks/time-tokens.sh"
publish_trace_coverage_fixture
source "$trace_checks/codex-receipts.sh"
compose stop loki
source "$trace_checks/model-clock.sh"

jq -e '.meta.provisioned and any(.dashboard.panels[]; .type == "traces" and .datasource.uid == "plow-tempo")' "$job/dashboard.json" > /dev/null
jq -n --arg from "$start" --arg to "$((start+110000))" '{
  from:$from,to:$to,queries:[{refId:"A",view:"threadTrace",threadId:"fixture:thread-selected",
    datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}}]
}' > "$job/lookup.json"
for name in first replay; do
  api --json @"$job/lookup.json" "$origin/api/ds/query" > "$job/$name.json"
done
id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/first.json")
[[ $(jq -er '.results.A.frames[0].data.values[0][0]' "$job/replay.json") == "$id" ]]
verify_trace_coverage_lookup
source "$trace_checks/coverage/timing-gaps.sh"
verify_timing_gaps
curl -fsS --max-time 10 "http://$tempo/api/traces/$id" > "$job/tempo.json"
node "$trace_checks/tempo.mjs" "$start" "$job/tempo.json" > /dev/null

jq --arg from "$((start+46010))" --arg to "$((start+46020))" '.from=$from | .to=$to' "$job/lookup.json" > "$job/narrow.json"
api -H 'Content-Type: application/json' --data-binary @"$job/narrow.json" "$origin/api/ds/query" > "$job/narrow-result.json"
narrow_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/narrow-result.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$narrow_id" > "$job/narrow-tempo.json"
jq -e '
  [.batches[].scopeSpans[].spans[]] as $spans |
  def rows($id): [$spans[] | select(any(.attributes[]; .key == "plow.evidence.id" and .value.stringValue == $id))];
  rows("call-digest") as $call | rows("fixture:fixture-run") as $run |
  ([$call, $run] | all(length == 1))
  and ($call[0].parentSpanId == $run[0].spanId)
  and (rows("command-digest") | length == 0)
  and (rows("call-local") | length == 0)
' "$job/narrow-tempo.json" > /dev/null
jq --arg from "$((start+46038))" --arg to "$((start+46050))" '.from=$from | .to=$to' "$job/lookup.json" > "$job/after-exec.json"
api -H 'Content-Type: application/json' --data-binary @"$job/after-exec.json" "$origin/api/ds/query" > "$job/after-exec-result.json"
after_exec_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/after-exec-result.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$after_exec_id" > "$job/after-exec-tempo.json"
jq -e '
  [.batches[].scopeSpans[].spans[]] |
  any(.name == "Agent run") and all(.name != "exec")
' "$job/after-exec-tempo.json" > /dev/null
jq '.queries[0].threadId = "fixture:missing"' "$job/lookup.json" > "$job/empty.json"
status=$(curl -sS --max-time 20 -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
  --data-binary @"$job/empty.json" -o "$job/empty-result.json" -w '%{http_code}' "$origin/api/ds/query")
[[ $status == 400 || $status == 404 ]]
jq -e '.results.A.error | contains("No measured spans")' "$job/empty-result.json" > /dev/null

source "$trace_checks/time-tokens-run.sh"
source "$trace_checks/run-spend.sh"
source "$trace_checks/fixtures/verifier.sh"
verify_legacy_timing_gaps

printf 'Verified Codex, T3, and CI evidence in native Tempo.\n'
