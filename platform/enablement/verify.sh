set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
job=$(mktemp -d /tmp/apparent-dev-plow-etl-XXXXXX)
suffix=${job##*-}
project=plow-etl-${suffix,,}
export PLOW_LGTM_WORKDIR="$job" PLOW_ETL_IMAGE="$project-runtime:local"
export PLOW_ETL_GRAFANA_IMAGE="$project-grafana:local"
export PLOW_PG_ADMIN_FILE="$job/pg-admin" PLOW_PG_WRITER_FILE="$job/pg-writer" PLOW_PG_READER_FILE="$job/pg-reader"
export PLOW_ETL_GRAFANA_PASSWORD_FILE="$job/etl-grafana-password"
export PLOW_ETL_LOKI_TENANT=plow-fixture
compose() { docker compose -f platform/compose.yaml -p "$project" "$@"; }
compose config -q
if [[ ${1:-} == --push ]]; then exit 0; fi
bash infra/lgtm/check.sh

for file in "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" \
  "$PLOW_ETL_GRAFANA_PASSWORD_FILE" "$job/grafana-password"; do
  openssl rand -hex 24 > "$file"
  chmod 444 "$file"
done
mkdir "$job/spool"

cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
    printf 'ETL verification failed. Evidence: %s\n' "$job" >&2
  fi
  compose down --volumes > "$job/cleanup.log" 2>&1
  rm -f "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" \
    "$PLOW_ETL_GRAFANA_PASSWORD_FILE" "$job/grafana-password"
}
trap cleanup EXIT

compose up -d --wait --wait-timeout 120 loki postgres
bash load/enablement/deploy/migrate.sh -f platform/compose.yaml -p "$project"
compose up -d --build --wait --wait-timeout 120 grafana-etl plow-etl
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
compose up -d --wait --wait-timeout 120 postgres
invoke PlowEtl/roll "$roll" retry-fixture > "$job/first-publication.json"
invoke PlowEtl/roll "$roll" replay-fixture > "$job/replay-publication.json"
diff -u <(jq -S . "$job/first-publication.json") <(jq -S . "$job/replay-publication.json")
[[ $(postgres "SELECT count(*) FROM plow_load.snapshots WHERE cutoff_ms = $rolling_cutoff") == 1 ]]

grafana_api() {
  local endpoint=$1
  shift
  curl -fsS --max-time 15 --user "admin:$(cat "$PLOW_ETL_GRAFANA_PASSWORD_FILE")" "http://$grafana/api/$endpoint" "$@"
}
grafana_api dashboards/uid/plow-runtime-ranking > "$job/dashboard.json"
jq -c --arg from "$start" --arg to "$rolling_cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[].targets[]|select(.datasource.uid=="plow-runtime-postgres")][0:1]}
' "$job/dashboard.json" > "$job/query.json"
grafana_api ds/query --json @"$job/query.json" > "$job/grafana.json"
jq -e 'any(.results[].frames[];
  (.schema.fields | map(.name)) as $names |
  (.data.values[$names | index("Category")] == ["Rust build"] and
   .data.values[$names | index("Runtime")] == [2300] and
   .data.values[$names | index("Executions")] == [2]))' "$job/grafana.json"

before=$(compose ps -q)
compose up -d --wait --wait-timeout 120 loki postgres grafana-etl plow-etl
[[ $(compose ps -q) == "$before" ]]
bash load/enablement/deploy/migrate.sh -f platform/compose.yaml -p "$project"
compose run --rm --no-deps plow-etl-register
compose run --rm --no-deps plow-etl-register
curl -fsS --max-time 10 "http://$admin/deployments" |
  jq -e '.deployments | map(.id) | select(length == 1 and all(.[]; type == "string"))' > "$job/registered-deployments.json"
for ((attempt=0; attempt<30; attempt++)); do
  postgres "SELECT cutoff_ms FROM plow_load.snapshots WHERE cutoff_ms % 300000 = 0 AND cutoff_ms <> $rolling_cutoff" \
    > "$job/scheduled-cutoff.txt"
  if [[ -s $job/scheduled-cutoff.txt ]]; then break; fi
  sleep 1
done
[[ -s $job/scheduled-cutoff.txt ]]
compose up -d --no-deps --force-recreate --wait --wait-timeout 120 restate
admin=$(compose port restate 9070)
[[ $admin == 127.0.0.1:* ]]
curl -fsS --max-time 5 --retry 15 --retry-all-errors --retry-delay 1 "http://$admin/deployments" |
  jq -e '.deployments | map(.id)' > "$job/recovered-deployments.json"
diff -u "$job/registered-deployments.json" "$job/recovered-deployments.json"
curl -fsS --max-time 5 "http://$admin/services/PlowEtl" >/dev/null
printf 'ETL candidate evidence: %s\n' "$job"
