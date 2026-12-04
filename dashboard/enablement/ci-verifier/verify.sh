if [[ ! -d node_modules/web-tree-sitter ]]; then npm ci --ignore-scripts; fi
node dashboard/enablement/ci-verifier/fixture.mjs "$job"
compose up -d --wait --wait-timeout 60 loki
verifier_loki=$(compose port loki 3100)
[[ $verifier_loki == 127.0.0.1:* ]]
curl -fsS --max-time 40 --retry 30 --retry-max-time 40 --retry-all-errors --retry-delay 1 \
  "http://$verifier_loki/ready" > /dev/null
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/ci-verifier-loki.json" "http://$verifier_loki/loki/api/v1/push"
node --input-type=module - "$job/ci-verifier-request.json" "$verifier_loki" <<'JS'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { readCiVerifier } from "./extract/loki.ts";
const input = JSON.parse(readFileSync(process.argv[2]));
const window = { startNs: String(BigInt(input.windowStartMs) * 1000000n), endNs: String(BigInt(input.cutoffMs) * 1000000n) };
const read = await readCiVerifier(window,{origin:"http://" + process.argv[3],tenant:"plow-fixture"});
assert.equal(read.partial,false);
assert.equal(read.evidence.length,6);
assert(read.evidence.every(({reference,record}) =>
  input.evidence.some(row => row.record.eventId === record.eventId && row.reference.lineSha256 === reference.lineSha256)));
JS
node transform/cli/main.ts --compile-ci-verifier "$job"
export PLOW_CI_VERIFIER_MODULE="$job/ci-verifier.mjs"
node transform/cli/main.ts < "$job/ci-verifier-request.json" > "$job/ci-verifier-publication.json"
jq -e '
  (.days | map(select(.observedAttempts > 0) | [
    .sampleCount,.medianMs,.observedAttempts,.reruns,.missingEarlierAttempts,.missingStepClock
  ])) == [[2,450000,2,0,0,0],[2,275000,4,1,1,1]]
  and (.receipts | length) == 6 and .conflicts == 0
  and .runCohorts == [{firstRank:1,lastRank:5,observedRuns:5,measuredRuns:4,unmeasuredRuns:1,medianMs:450000}]
  and (.receipts[] | select(.runId == "101") | [
    .attemptQueueMs,.jobQueueMs,.jobRuntimeMs,.stepRuntimeMs,.sampleMs
  ]) == [2000,5000,430000,400000,400000]
  and (.receipts[] | select(.runId == "101") | .runToLastJobMs) == 440000
  and (.receipts[] | select(.runId == "101") | .jobs | map(select(.name == "platform")) | .[0] |
    [.id,.queueMs,.elapsedMs,.steps[0].name,.steps[0].elapsedMs]) == ["10101",5000,430000,"Platform verification",400000]
  and (.receipts[] | select(.runId == "103" and .attempt == 3) | .runToLastJobMs) == null
  and (.receipts[] | select(.runId == "101") | .jobSummary) == {started:["grafana-integration","platform","worker-policies"],last:["platform"]}
  and (.receipts[] | select(.runId == "104") | .jobs | map(select(.name == "platform")) | .[0].steps[0].elapsedMs) == null
  and (.receipts[] | select(.runId == "103" and .attempt == 3) | [
    .attemptQueueMs,.stepRuntimeMs,.sampleMs
  ]) == [null,580000,null]
' "$job/ci-verifier-publication.json" > /dev/null

# Excluded first attempts occupy places in a batch without contributing a duration.
jq '.evidence as $rows |
  ($rows | map(select(.record.runId == "104")) | first) as $template |
  .evidence += [range(210;220) as $id | $template |
    .record.runId = ($id | tostring) | .record.eventId = ("cohort-fixture-" + ($id | tostring)) |
    .record.runCreatedMs = ($rows | map(.record.runCreatedMs | tonumber) | min) - 1000 - $id |
    .record.stepStartedMs = null | .record.stepCompletedMs = null
  ]' "$job/ci-verifier-request.json" |
  node transform/cli/main.ts > "$job/ci-verifier-batches.json"
jq -e '.runCohorts == [
  {firstRank:1,lastRank:10,observedRuns:10,measuredRuns:4,unmeasuredRuns:6,medianMs:450000},
  {firstRank:11,lastRank:15,observedRuns:5,measuredRuns:0,unmeasuredRuns:5,medianMs:null}
]' "$job/ci-verifier-batches.json" >/dev/null

jq '.evidence += [(.evidence[] | select(.record.runId == "102") | .record.eventId = "conflicting-fixture-revision")]' \
  "$job/ci-verifier-request.json" | node transform/cli/main.ts > "$job/ci-verifier-conflict.json"
jq -e '.conflicts == 1 and ([.receipts[] | select(.runId == "102")] | length) == 0' "$job/ci-verifier-conflict.json" > /dev/null

jq '.evidence |= map(select(.record.eventId == "older-fixture-revision"))' \
  "$job/ci-verifier-request.json" | node transform/cli/main.ts > "$job/ci-verifier-legacy.json"
jq -e '(.receipts | length) == 1 and .receipts[0].jobs == null' "$job/ci-verifier-legacy.json" > /dev/null

if [[ ${1:-} == --ci-verifier ]]; then
  sql -c 'CREATE SCHEMA plow_load; CREATE ROLE plow_writer; GRANT USAGE ON SCHEMA plow_load TO plow_writer' > /dev/null
fi
sql < load/postgres/migrations/ci/010-ci-verifier.sql > /dev/null
sql < load/postgres/migrations/ci/011-ci-run-investigation.sql > /dev/null
sql < load/postgres/migrations/ci/037-ci-verifier-run-cohorts.sql > /dev/null
verifier_query() {
  local uid=$1 name=$2
  shift 2
  api "$origin/api/dashboards/uid/$uid" > "$job/$uid.json"
  jq -e '.meta.provisioned' "$job/$uid.json" > /dev/null
  jq --arg ids "$*" --arg run "${verifier_run:-101}" --arg attempt "${verifier_attempt:-1}" '
    ($ids | split(" ") | map(tonumber)) as $ids
    | {from:"now-7d",to:"now",queries:[(.dashboard.panels[] | ., .panels[]?) | .id as $panel
      | select($ids | index($panel)) | .targets[0] | .refId = ($panel | tostring)
      | .rawSql |= (gsub("\\$\\{run:sqlstring\\}"; "\u0027" + $run + "\u0027")
                 | gsub("\\$\\{attempt:sqlstring\\}"; "\u0027" + $attempt + "\u0027"))]}
  ' "$job/$uid.json" > "$job/$name-request.json"
  api -H 'Content-Type: application/json' --data-binary @"$job/$name-request.json" \
    "$origin/api/ds/query" > "$job/$name.json"
  jq -e '.results | all(.status == 200 and .error == null)' "$job/$name.json" > /dev/null
}
verifier_frames() {
  jq -ce --arg id "$2" '.results[$id].frames[0] | .schema.fields as $fields | .data.values as $values |
    [$fields | keys[] | {key:$fields[.].name,value:$values[.]}] | from_entries' "$job/$1.json"
}
verifier_publish() {
  { printf '%s\n' 'SET ROLE plow_writer; SELECT plow_load.publish_ci_verifier($fixture$'
    cat "$1"
    printf '%s\n' '$fixture$::jsonb);'
  } | sql
}
verifier_query plow-ci-verifier verifier-unpublished 5
verifier_frames verifier-unpublished 5 | jq -e '.Value[0] == "Awaiting publication"' > /dev/null
jq 'del(.runCohorts) | .cutoffMs -= 2' "$job/ci-verifier-publication.json" > "$job/ci-verifier-before-cohorts.json"
verifier_publish "$job/ci-verifier-before-cohorts.json" > /dev/null
verifier_query plow-ci-verifier verifier-legacy-batches 2 3
jq -e 'all(.results[]; .status == 200 and all(.frames[]?.data.values[]?; length == 0))' "$job/verifier-legacy-batches.json" >/dev/null
jq '.evidence = [] | .partial = true | .cutoffMs -= 1' "$job/ci-verifier-request.json" |
  node transform/cli/main.ts > "$job/ci-verifier-partial-publication.json"
verifier_publish "$job/ci-verifier-partial-publication.json" > /dev/null
verifier_query plow-ci-verifier verifier-partial 3 5
verifier_frames verifier-partial 5 | jq -e '.Value[0] == "Partial Loki read" and .Value[3] == null' > /dev/null
jq -e '.results["3"] | .status == 200 and all(.frames[]?.data.values[]?; length == 0)' "$job/verifier-partial.json" > /dev/null

verifier_publish "$job/ci-verifier-publication.json" > "$job/verifier-publish.log"
verifier_publish "$job/ci-verifier-publication.json" | cmp "$job/verifier-publish.log" -
verifier_publish "$job/ci-verifier-partial-publication.json" | cmp "$job/verifier-publish.log" -
jq -n '{from:"now-7d",to:"now",queries:[{refId:"A",datasource:{uid:"plow-runtime-postgres",type:"postgres"},
  format:"table",rawQuery:true,rawSql:"SELECT run_id, run_to_last_job_ms, jobs::text AS jobs, last_jobs::text AS last_jobs FROM plow_read.ci_run_investigation WHERE run_id = \u0027101\u0027 AND attempt = 1"}]}' \
  > "$job/verifier-inventory-request.json"
api -H 'Content-Type: application/json' --data-binary @"$job/verifier-inventory-request.json" \
  "$origin/api/ds/query" > "$job/verifier-inventory.json"
verifier_frames verifier-inventory A | jq -e '
  .run_id == ["101"] and (.run_to_last_job_ms[0] | tonumber) == 440000
  and (.last_jobs[0] | fromjson) == ["platform"]
  and (.jobs[0] | fromjson | map(.name) | sort) == ["grafana-integration","platform","worker-policies"]
  and (.jobs[0] | fromjson | map(select(.name == "worker-policies")) | .[0] |
    [.id,.elapsedMs,.steps[0].name,.steps[0].elapsedMs]) == ["10121",5000,"Worker policy preparation",4000]
  and (.jobs[0] | fromjson | map(.steps[0] | [.nativeCompileOutcome,.nativeCompileElapsedMs]) | sort)
    == [["cached",null],["compiled",2500],["compiled",3200]]
' > /dev/null
verifier_query plow-ci-verifier verifier-history 2 3 4 5
verifier_frames verifier-history 2 | jq -e '.Batch == ["Runs 1–5 · 4/5 measured"] and (.["Median (s)"] | map(tonumber)) == [450]' > /dev/null
verifier_frames verifier-history 3 | jq -e '(.Measured | map(tonumber)) == [4] and (.["Without measurement"] | map(tonumber)) == [1]' > /dev/null
verifier_frames verifier-history 5 | jq -e '.Value[0] == "Retained observations · total coverage unknown"' > /dev/null
verifier_query plow-ci-verifier verifier-exact 12 13
verifier_frames verifier-exact 12 | jq -e --slurpfile ref "$job/ci-verifier-pin.json" '
  .["CI run"] == ["101"] and .Job == ["10101"] and ( .Step == [5] or .Step == ["5"] )
  and .["Head SHA"] == ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"]
  and (.["Receipt path"][0] | endswith("&hour=" + $ref[0].labels.plow_hour))
  and .["Loki nanoseconds"] == [$ref[0].timestampNs] and .["Receipt SHA-256"] == [$ref[0].lineSha256]
' > /dev/null
verifier_frames verifier-exact 13 | jq -e '
  .["Clock or interval"] as $names | ( .["Elapsed (s)"] | map(if . == null then null else tonumber end) ) as $ms |
  $ms[$names | index("Whole job")] == 430 and $ms[$names | index("Step execution")] == 400
' > /dev/null
verifier_run=103 verifier_attempt=2 verifier_query plow-ci-verifier verifier-missing 12 13
verifier_frames verifier-missing 12 | jq -e '.Status == ["No retained observation"]' > /dev/null
verifier_frames verifier-missing 13 | jq -e '.["Clock or interval"] == ["No retained observation"]' > /dev/null
jq '{from:((.timestampNs | .[0:-6] | tonumber) - 1 | tostring),
     to:((.timestampNs | .[0:-6] | tonumber) + 1 | tostring),
     queries:[{refId:"A",datasource:{uid:"plow-source-evidence",type:"loki"},
       expr:("{plow_source=\"github_history\",plow_hour=\"" + .labels.plow_hour +
             "\"} | label_format plow_clock=`{{ unixEpochNanos __timestamp__ }}` | plow_clock=\"" +
             .timestampNs + "\"")}]}' "$job/ci-verifier-pin.json" > "$job/verifier-pin-request.json"
api -H 'Content-Type: application/json' --data-binary @"$job/verifier-pin-request.json" \
  "$origin/api/ds/query" > "$job/verifier-pin.json"
jq -er '.results.A.frames[] | .data.values[2][] | select(type == "string")' "$job/verifier-pin.json" |
  tr -d '\n' | sha256sum | cut -d ' ' -f1 | cmp <(jq -r .lineSha256 "$job/ci-verifier-pin.json") -
for view in history exact pin inventory; do
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-ci-verifier \
    bash dashboard/enablement/verify.sh --mcp-probe "$job/verifier-$view-request.json" "$job/verifier-$view.json" \
    "$job/verifier-$view-mcp.json" --ignore-query-stats -p "$project" -f "$job/compose.yaml"
done
printf 'Grafana Viewer and MCP verified retained verifier execution and exact clock evidence.\n'
