set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../../.."
job=$(mktemp -d /tmp/apparent-dev-plow-etl-XXXXXX)
suffix=${job##*-}
project=plow-etl-${suffix,,}
export PLOW_LGTM_WORKDIR="$job" PLOW_ETL_IMAGE="$project-runtime:local"
export PLOW_ETL_GRAFANA_IMAGE="$project-grafana:local"
export PLOW_CAPTURE_IMAGE="$project-capture:local" PLOW_CODEX_SCOPE=fork-proof
export PLOW_CODEX_SESSIONS="$job/rollouts"
export PLOW_PG_ADMIN_FILE="$job/pg-admin" PLOW_PG_WRITER_FILE="$job/pg-writer" PLOW_PG_READER_FILE="$job/pg-reader"
export PLOW_ETL_GRAFANA_PASSWORD_FILE="$job/etl-grafana-password"
export PLOW_ETL_LOKI_TENANT=plow-fixture
compose_files=(-f platform/compose.yaml)
compose() { docker compose "${compose_files[@]}" -p "$project" "$@"; }
up() { compose up -d --wait --wait-timeout 120 "$@"; }
compose config -q
if [[ ${1:-} == --push ]]; then exit 0; fi

cleanup() {
  local status=$? cleanup_status=0
  trap '' INT TERM
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
    printf 'ETL verification failed. Evidence: %s\n' "$job" >&2
  fi
  compose --profile capture-codex --profile register down --volumes --remove-orphans \
    > "$job/cleanup.log" 2>&1 || cleanup_status=$?
  docker image rm "$PLOW_CAPTURE_IMAGE" >> "$job/cleanup.log" 2>&1 || true
  rm -f "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" \
    "$PLOW_ETL_GRAFANA_PASSWORD_FILE" "$job/grafana-password"
  if (( cleanup_status != 0 )); then
    printf 'ETL cleanup failed. Evidence: %s\n' "$job" >&2
  fi
  if (( status != 0 )); then exit "$status"; fi
  exit "$cleanup_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
source platform/enablement/verification/merge-trigger/verify.sh
prepare_merge_trigger_fixture
compose_files+=(-f platform/runtime/merge-trigger.compose.yaml -f "$job/merge-trigger.compose.yaml")

for file in "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" \
  "$PLOW_ETL_GRAFANA_PASSWORD_FILE" "$job/grafana-password"; do
  openssl rand -hex 24 > "$file"
  chmod 444 "$file"
done
mkdir "$job/spool" "$PLOW_CODEX_SESSIONS"

up loki postgres
bash load/enablement/deploy/migrate.sh -f platform/compose.yaml -p "$project"
build=(--build)
if [[ ${PLOW_VERIFY_PREPARED_IMAGES:-} == 1 ]]; then
  export PLOW_ETL_IMAGE=plow-ci-etl:local PLOW_ETL_GRAFANA_IMAGE=plow-ci-grafana:local
  build=(--no-build)
fi
up "${build[@]}" grafana-etl plow-etl
compose run --rm --no-deps plow-etl-register platform/runtime/register.ts
loki=$(compose port loki 3100)
ingress=$(compose port restate 8080)
admin=$(compose port restate 9070)
grafana=$(compose port grafana-etl 3000)
for endpoint in "$loki" "$ingress" "$admin" "$grafana"; do [[ $endpoint == 127.0.0.1:* ]]; done

invoke() { curl -fsS --max-time 45 "http://$ingress/$1" --json "$2" -H "Idempotency-Key: $3"; }
loki_http() { curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' "http://$loki/$1" "${@:2}"; }
postgres() {
  compose exec -T postgres sh -ec 'export PGPASSWORD=$(cat /run/secrets/plow_pg_admin); exec psql -X -wAt -U postgres -d plow -c "$1"' _ "$1"
}

cutoff=$(date +%s%3N)
start=$((cutoff - 360000))
end=$((start + 1700))
thread='fixture-etl-thread'
labels='{"plow_source":"t3_file_actions"}'
record() {
  jq -nc --arg thread "$thread" --arg id "$1" --arg method "$2" --argjson started "$3" --argjson completed "$4" '
    {kind:"t3_file_actions",method:$method,threadId:$thread,turnId:"fixture-etl-turn",
     item:{type:"commandExecution",id:$id,command:"cargo build",startedAtMs:$started,completedAtMs:$completed}}'
}
push_pair() {
  local id=$1 started=$2 completed=$3 line_a line_b digest
  line_a=$(record "$id" item/started "$started" null)
  line_b=$(record "$id" item/completed "$started" "$completed")
  jq -nc --argjson labels "$labels" --arg a "${started}000000" --arg b "${completed}000000" \
    --arg x "$line_a" --arg y "$line_b" '{streams:[{stream:$labels,values:[[$a,$x],[$b,$y]]}]}' > "$job/loki-push.json"
  loki_http loki/api/v1/push --json @"$job/loki-push.json"
  digest=$(printf '%s' "$line_b" | sha256sum | cut -d' ' -f1)
  for ((attempt=0; attempt<10; attempt++)); do
    if compose exec -T plow-etl node --input-type=module -e '
      import {discover} from "./extract/loki.ts";
      console.log(JSON.stringify(await discover({startNs:process.argv[1],endNs:process.argv[2]}, {
        origin:process.env.PLOW_ETL_LOKI_ORIGIN,tenant:process.env.PLOW_ETL_LOKI_TENANT
      })));' "${started}000000" "$((completed+1))000000" > "$job/discovery.json" \
      && jq -e --arg digest "$digest" '.references[]|select(.lineSha256==$digest)' \
        "$job/discovery.json" > "$job/reference.json"; then return; fi
    sleep 1
  done
  return 1
}
push_pair fixture-source "$start" "$end"
invoke PlowEtl/source @"$job/reference.json" source-fixture > "$job/source.json"
[[ $(postgres "SELECT count(*) FROM plow_load.executions WHERE invocation_id = 'fixture-source'") == 1 ]]

push_pair fixture-dropped "$((end + 1000))" "$((end + 1600))"
[[ $(postgres "SELECT count(*) FROM plow_load.executions WHERE invocation_id = 'fixture-dropped'") == 0 ]]
range=$(jq -nc --argjson start "$((start - 1))" --argjson cutoff "$cutoff" '{startMs:$start,cutoffMs:$cutoff}')
invoke PlowEtl/reconcile "$range" reconcile-fixture > "$job/reconcile.json"
[[ $(postgres "SELECT count(*) FROM plow_load.executions WHERE invocation_id = 'fixture-dropped'") == 1 ]]

rolling_cutoff=$((cutoff + 1))
roll=$(jq -nc --argjson cutoff "$rolling_cutoff" '{cutoffMs:$cutoff}')
compose stop postgres
invoke PlowEtl/roll/send "$roll" retry-fixture > "$job/retry-admission.json"
for ((attempt=0; attempt<30; attempt++)); do
  compose logs plow-etl > "$job/retry.log"
  if grep -Fq 'Stage process failed' "$job/retry.log"; then break; fi
  sleep 1
done
grep -Fq 'Stage process failed' "$job/retry.log"
up postgres
invoke PlowEtl/roll "$roll" retry-fixture > "$job/first-publication.json"
invoke PlowEtl/roll "$roll" replay-fixture > "$job/replay-publication.json"
diff -u <(jq -S . "$job/first-publication.json") <(jq -S . "$job/replay-publication.json")
[[ $(postgres "SELECT count(*) FROM plow_load.snapshots WHERE cutoff_ms = $rolling_cutoff") == 1 ]]

grafana_api() {
  local endpoint=$1
  shift
  curl -fsS --max-time 15 --user "admin:$(cat "$PLOW_ETL_GRAFANA_PASSWORD_FILE")" "http://$grafana/api/$endpoint" "$@"
}
jq '{dashboard:.}' dashboard/fixtures/archived-dashboards/plow-runtime-ranking.json > "$job/dashboard.json"
jq -c --arg from "$start" --arg to "$rolling_cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[].targets[]|select(.datasource.uid=="plow-runtime-postgres")][0:1]}
' "$job/dashboard.json" > "$job/query.json"
grafana_api ds/query --json @"$job/query.json" > "$job/grafana.json"
jq -e 'any(.results[].frames[];
  (.schema.fields | map(.name)) as $names |
  (.data.values[$names | index("Category")] == ["Rust build"] and
   .data.values[$names | index("Runtime")] == [2300] and
   .data.values[$names | index("Executions")] == [2]))' "$job/grafana.json"

overview_threads=fixture:overview-thread
jq -nc --arg thread "$overview_threads" --argjson cutoff "$rolling_cutoff" '
  ($cutoff - 300000) as $done | ($cutoff - 1000) as $observed |
  {streams:[
    {stream:{plow_source:"t3_history"},values:(
      [range(0;1100) | [($done-1|tostring)+"000000",
        ({kind:"t3_pr_link",eventId:("unrelated-link-"+tostring)}|tojson)]] +
      [[($done|tostring)+"000000",
      ({kind:"t3_activity_run",eventId:"overview-run",threadKey:$thread,timestampMs:$done,
        observedMs:$done,revisionMs:$done,run:{id:"overview-run",requestedMs:($done-60000),
          startedMs:($done-30000),completedMs:$done}}|tojson)]])},
    {stream:{plow_source:"github_history"},values:[[($done|tostring)+"000000",
      ({kind:"github_actions_job",eventId:"overview-ci-job",repository:"fixture/plow",
        runId:"5",attempt:"2",jobId:"8",jobName:"verify",timestampMs:$done,observedMs:$done,conclusion:"success",
        createdMs:($done-60000),startedMs:($done-15000),completedMs:$done}|tojson)]]},
    {stream:{plow_source:"t3_thread_observation"},values:[[($observed|tostring)+"000000",
      ({schemaVersion:1,kind:"t3_thread_observation",eventId:"overview-observation",threadKey:$thread,
        observedMs:$observed,timestampMs:$observed,status:"running",turnId:"fixture-turn",turnState:"running",
        turnRequestedMs:($cutoff-6000),turnStartedMs:($cutoff-3000)}|tojson)],
      [($observed|tostring)+"000000",({schemaVersion:2,kind:"t3_thread_observation",
        eventId:"fixture:overview-stock",threadKey:$thread,title:"Verify current thread titles",observedMs:$observed,timestampMs:$observed,
        status:"completed",latestRunId:"prior-fixture-run",latestRunCompletedMs:($cutoff-9000),
        activeRunId:"active-fixture-run",activityRunStatus:"running",activityRunStartedMs:($cutoff-3000)}|tojson)],
      [($observed|tostring)+"000000",({schemaVersion:2,kind:"t3_thread_observation_coverage",
        eventId:"fixture:shell-coverage",scope:"fixture",observedMs:$observed,timestampMs:$observed,
        scannedCount:6794,candidateCount:1,emittedCount:1,partial:false}|tojson)]]}
  ]}' > "$job/overview-evidence.json"
loki_http loki/api/v1/push --json @"$job/overview-evidence.json"
[[ $(postgres "SELECT count(*) FROM plow_read.overview_snapshots") == 0 ]]
invoke PlowOverview/roll "$roll" overview-first > "$job/overview-first.json"
invoke PlowOverview/roll "$roll" overview-replay > "$job/overview-replay.json"
diff -u <(jq -S . "$job/overview-first.json") <(jq -S . "$job/overview-replay.json")
overview=$(compose exec -T postgres sh -ec 'export PGPASSWORD=$(cat /run/secrets/plow_pg_reader); exec psql -h 127.0.0.1 -X -wAt -U plow_dashboard -d plow -c "$1"' _ \
  "SELECT count(*) FROM plow_read.overview_snapshots s JOIN plow_read.overview_active_threads t USING (snapshot_id)
   WHERE s.cutoff_ms=$rolling_cutoff AND s.version=3 AND s.work_share_ratio=0.5 AND s.measured_thread_count=1
     AND s.coverage->>'partial'='false'
     AND EXISTS (SELECT FROM plow_read.overview_operations o WHERE o.snapshot_id=s.snapshot_id
       AND o.category='CI' AND o.operation='verify · Job execution' AND o.runtime_ms=15000)
     AND t.thread_key='$overview_threads' AND t.status='running'")
[[ $overview == 1 ]]

before=$(compose ps -q)
up loki postgres grafana-etl plow-etl
[[ $(compose ps -q) == "$before" ]]
bash load/enablement/deploy/migrate.sh -f platform/compose.yaml -p "$project"
critical_url="http://$admin/services/PlowCriticalPath"
critical_deployment=$(curl -fsS --max-time 10 "$critical_url" | jq -er .deployment_id)
curl -fsS --max-time 10 -X PATCH "$critical_url" --json '{"inactivity_timeout":"4m"}' > /dev/null
compose run --rm --no-deps plow-etl-register
compose run --rm --no-deps plow-etl-register
curl -fsS --max-time 10 "$critical_url" |
  jq -e --arg deployment "$critical_deployment" '.deployment_id == $deployment and .inactivity_timeout == "13m"' > /dev/null
curl -fsS --max-time 10 "http://$admin/deployments" |
  jq -e '.deployments | map(.id) | sort | select(length == 7 and all(.[]; type == "string"))' > "$job/registered-deployments.json"
for ((attempt=0; attempt<30; attempt++)); do
  postgres "SELECT cutoff_ms FROM plow_read.thread_trace_publication WHERE cutoff_ms % 900000 = 0"     > "$job/scheduled-threads.txt"
  postgres "SELECT cutoff_ms FROM plow_load.pr_cycle_time WHERE cutoff_ms % 3600000 = 0" > "$job/scheduled-pr-cycle-time.txt"
  postgres "SELECT cutoff_ms FROM plow_read.spend_latest WHERE cutoff_ms % 900000 = 0" > "$job/scheduled-spend.txt"
  if [[ -s $job/scheduled-pr-cycle-time.txt && -s $job/scheduled-threads.txt && -s $job/scheduled-spend.txt ]]; then break; fi
  sleep 1
done
[[ -s $job/scheduled-pr-cycle-time.txt && -s $job/scheduled-threads.txt && -s $job/scheduled-spend.txt ]]
source platform/enablement/verification/retired-schedules.sh
verify_merge_trigger
source platform/enablement/verification/pr-cycle-time.sh
source platform/enablement/verification/pr-cycle/ownership.sh
source platform/enablement/verification/spend.sh
source platform/enablement/verification/spend-fork.sh
source platform/enablement/verification/spend-windows.sh
source platform/enablement/verification/critical-path.sh
invoke PlowCriticalPath/roll "$roll" metadata-first > "$job/metadata-first.json"
invoke PlowCriticalPath/roll "$roll" metadata-replay > "$job/metadata-replay.json"
diff -u "$job/metadata-first.json" "$job/metadata-replay.json"
[[ $(postgres "SELECT count(*) FROM plow_read.thread_metadata
  WHERE thread_key='$overview_threads' AND title='Verify current thread titles'
    AND extract(epoch FROM observed_at) * 1000 = $rolling_cutoff - 1000") == 1 ]]
up --no-deps --force-recreate restate
admin=$(compose port restate 9070)
[[ $admin == 127.0.0.1:* ]]
curl -fsS --max-time 5 --retry 15 --retry-all-errors --retry-delay 1 "http://$admin/deployments" |
  jq -e '.deployments | map(.id) | sort' > "$job/recovered-deployments.json"
diff -u "$job/registered-deployments.json" "$job/recovered-deployments.json"
for service in PlowEtl PlowOverview PlowThreadTraces PlowCycleTime PlowSpend PlowCriticalPath PlowMergeTrigger PlowMergeBatch; do
  curl -fsS --max-time 5 "http://$admin/services/$service" >/dev/null
done
printf 'ETL candidate evidence: %s\n' "$job"
