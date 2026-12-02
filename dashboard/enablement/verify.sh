set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
case ${1:-} in
  --mcp-probe)
    shift
    exec node dashboard/enablement/grafana-mcp.ts "$@"
    ;;
  --mcp-status)
    shift
    exec node dashboard/enablement/grafana-mcp.ts --status "$@"
    ;;
esac
python3 platform/enablement/verification/dashboard-recovery.py
root=$PWD
job=$(mktemp -d /tmp/apparent-dev-plow-runtime-XXXXXX)
suffix=${job##*-}
project=plow-runtime-${suffix,,}
export PLOW_PG_READER_FILE="$job/reader-password"
export PLOW_ETL_GRAFANA_PASSWORD_FILE="$job/grafana-password"
export PLOW_MCP_TOKEN_FILE="$job/mcp-token"
export GOMAXPROCS=${GOMAXPROCS:-2}
image_option=(--no-build)
if [[ -z ${PLOW_ETL_GRAFANA_IMAGE:-} ]]; then
  export PLOW_ETL_GRAFANA_IMAGE="$project:local"
  image_option=(--build)
fi
export PLOW_ETL_GRAFANA_PORT=0
export PLOW_ETL_PG_HOST=postgres:5432 PLOW_ETL_PG_DATABASE=plow
export PLOW_ETL_PG_USER=plow_dashboard PLOW_ETL_PG_SSLMODE=disable

cat > "$job/compose.yaml" <<YAML
include:
  - "$root/dashboard/enablement/deploy/etl.compose.yaml"
services:
  loki:
    image: grafana/loki:3.6.2
    command: [-config.file=/etc/plow/loki.yaml]
    volumes:
      - "$root/platform/legacy/loki.yaml:/etc/plow/loki.yaml:ro"
    ports:
      - target: 3100
        published: "0"
        host_ip: 127.0.0.1
  postgres:
    image: postgres:17-alpine@sha256:f9cf3e1f0066f0eb0c48707d864f0ac5941e9ff454a072077d97a4d278d07d73
    environment:
      POSTGRES_DB: plow
      POSTGRES_HOST_AUTH_METHOD: scram-sha-256
      POSTGRES_PASSWORD_FILE: /run/secrets/fixture_postgres_password
    secrets: [fixture_postgres_password]
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "postgres", "-d", "plow", "-h", "127.0.0.1"]
      interval: 2s
      timeout: 2s
      retries: 30
secrets:
  fixture_postgres_password:
    file: "$job/postgres-password"
YAML

compose() { docker compose -p "$project" -f "$job/compose.yaml" "$@"; }
compose config -q
if [[ ${1:-} == --push ]]; then
  bash dashboard/enablement/demo/verify.sh --push
  exec node --check dashboard/enablement/grafana-mcp.ts
fi

openssl rand -hex 24 > "$PLOW_PG_READER_FILE"
openssl rand -hex 24 > "$PLOW_ETL_GRAFANA_PASSWORD_FILE"
openssl rand -hex 24 > "$job/postgres-password"
chmod 444 "$PLOW_PG_READER_FILE" "$PLOW_ETL_GRAFANA_PASSWORD_FILE" "$job/postgres-password"

cleanup() {
  local status=$?
  if (( status != 0 )); then compose logs > "$job/compose.log" 2>&1 || true; fi
  compose down --volumes > "$job/cleanup.log" 2>&1 || true
  rm -f "$job/reader-password" "$job/grafana-password" "$job/postgres-password" "$PLOW_MCP_TOKEN_FILE"
  printf 'Dashboard verification evidence: %s\n' "$job"
}
trap cleanup EXIT
sql() { compose exec -T postgres psql -XAt -v ON_ERROR_STOP=1 -U postgres -d plow "$@"; }

compose up -d --wait --wait-timeout 90 postgres
sql < dashboard/fixtures/runtime.sql > "$job/seed.log"
sql < dashboard/fixtures/overview.sql >> "$job/seed.log"
sql -c "ALTER ROLE plow_dashboard PASSWORD '$(cat "$PLOW_PG_READER_FILE")'" > /dev/null
[[ $(sql -c "SELECT has_table_privilege('plow_dashboard','plow_read.snapshots','SELECT')
             AND NOT has_table_privilege('plow_dashboard','plow_read.snapshots','UPDATE')") == t ]]
compose up -d "${image_option[@]}" --wait --wait-timeout 120 grafana-etl
endpoint=$(compose port grafana-etl 3000)
[[ $endpoint == 127.0.0.1:* ]]
origin="http://$endpoint"
admin="admin:$(cat "$PLOW_ETL_GRAFANA_PASSWORD_FILE")"

curl -fsS --max-time 10 --user "$admin" -H 'Content-Type: application/json' \
  --data '{"name":"dashboard-proof","role":"Viewer"}' "$origin/api/serviceaccounts" > "$job/account.json"
account=$(jq -er .id "$job/account.json")
token=$(curl -fsS --max-time 10 --user "$admin" -H 'Content-Type: application/json' \
  --data '{"name":"loopback-proof","secondsToLive":600}' "$origin/api/serviceaccounts/$account/tokens" | jq -er .key)
api() { curl -sS --fail-with-body --max-time 10 -H "Authorization: Bearer $token" "$@"; }
printf '%s\n' "$token" > "$PLOW_MCP_TOKEN_FILE"
chmod 444 "$PLOW_MCP_TOKEN_FILE"
compose build grafana-etl-mcp

if [[ ${1:-} == --ci-verifier ]]; then
  (source dashboard/enablement/ci-verifier/verify.sh)
  exit
fi

source dashboard/enablement/overview/ci-investigation-coverage.sh
(source dashboard/enablement/ci-verifier/verify.sh)
source dashboard/enablement/overview/retirement.sh
api "$origin/api/datasources/uid/plow-runtime-postgres" |
  jq -e '.readOnly and .secureJsonFields.password' > /dev/null
invocation=$(sql -c "SELECT encode(convert_to(json_build_array('codex_history', 'fixture-session-B', 'fixture-exec/1')::text, 'UTF8'), 'hex')")


query() {
  local view=$1
  local name=$2
  jq --arg selection "${3-"'41:Compound shell invocation'"}" \
    --arg invocation "${4-$invocation}" '
      {from:"now-24h",to:"now",queries:[.dashboard.panels[]|select(.id==1)|.targets[0]|
      .rawSql |= (gsub("\\$\\{selection:sqlstring\\}"; $selection)
      | gsub("\\$\\{invocation:sqlstring\\}"; "\u0027" + $invocation + "\u0027"))]}
    ' "$job/$view.json" > "$job/$name-request.json"
  api -H 'Content-Type: application/json' --data-binary @"$job/$name-request.json" \
    "$origin/api/ds/query" > "$job/$name-response.json"
  jq -ce '.results.A.frames[0] | [.schema.fields[].name] as $names | .data.values as $values |
    [range(0; $names | length) | {key:$names[.], value:$values[.]}] | from_entries' "$job/$name-response.json"
}
verify_mcp() {
  local view=$1
  local name=$2
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID="plow-runtime-$view" \
    node dashboard/enablement/grafana-mcp.ts "$job/$name-request.json" "$job/$name-response.json" \
    "$job/$name-mcp.json" --ignore-query-stats -p "$project" -f "$job/compose.yaml"
}

query ranking ranked | jq -e '
  .Rank == [1,2,3] and .Runtime == [54000,26000,8000] and .Executions == [2,1,1]
  and .["Affected / active threads"] == ["2 / 10","1 / 10","1 / 10"]
  and .Freshness == ["Stale cutoff","Stale cutoff","Stale cutoff"]
  and .Coverage == ["Partial","Partial","Partial"] and .["Unknown runtime"] == [1,1,1]
  and (.Snapshot | unique) == ["41"] and (.["Ranking state"] | unique) == ["Ranked"]
  and (.["Runtime by source"] | map(fromjson) | unique) == [[{source:"codex_history",timed:5,untimed:1}]]
  and (.["Measured clocks by source"] | map(fromjson) | unique) == [[{source:"codex_history",clock:"unknown",timed:5}]]
  and (.["Next diagnostic"] | unique) == [null]' > /dev/null
verify_mcp ranking ranked
query invocations selected | jq -e '.Session == ["fixture-session-A","fixture-session-B","fixture-session-A"]
  and .Runtime == [48000,6000,null]' > /dev/null
verify_mcp invocations selected

sql -c "INSERT INTO plow_read.snapshots VALUES
 (42,1,0,(extract(epoch FROM now()) * 1000)::bigint,now(),'{\"partial\":false}',0)" > /dev/null
query ranking empty | jq -e '._selection == [null] and .Rank == [null] and .Freshness == ["Current cutoff"]
  and .Snapshot == ["42"] and .["Runtime by source"] == ["[]"] and .["Ranking state"] == ["No invocation rows published"]
  and .["Measured clocks by source"] == ["[]"]
  and (.["Next diagnostic"][0] | contains("source volume"))' > /dev/null
verify_mcp ranking empty
sql -c "INSERT INTO plow_read.invocations (snapshot_id,source,session_id,invocation_id,evidence)
  VALUES (42,'github_history','fixture-untimed-session','fixture-untimed','{}')" > /dev/null
query ranking untimed | jq -e '.Snapshot == ["42"] and .Rank == [null] and .["Ranking state"] == ["No measured runtime"]
  and (.["Runtime by source"][0] | fromjson) == [{source:"github_history",timed:0,untimed:1}]
  and .["Measured clocks by source"] == ["[]"]
  and (.["Next diagnostic"][0] | contains("collector reports in Plow health"))' > /dev/null
verify_mcp ranking untimed
sql -c "UPDATE plow_read.invocations SET duration_ms = 1000 WHERE snapshot_id = 42" > /dev/null
query ranking unranked | jq -e '.Rank == [null] and .["Ranking state"] == ["No ranked categories"]
  and (.["Runtime by source"][0] | fromjson) == [{source:"github_history",timed:1,untimed:0}]
  and (.["Measured clocks"][0] | fromjson) == [{clock:"unknown",timed:1}]
  and (.["Next diagnostic"][0] | contains("classification coverage"))' > /dev/null
sql -c "UPDATE plow_read.invocations SET evidence = jsonb_build_object('clockKind','ci_step') WHERE snapshot_id = 42;
  INSERT INTO plow_read.invocations (snapshot_id,source,session_id,invocation_id,duration_ms,evidence)
  VALUES (42,'codex_history','fixture-envelope-session','fixture-envelope',2000,jsonb_build_object('clockKind','tool_envelope')),
         (42,'github_history','fixture-envelope-session','fixture-envelope',3000,jsonb_build_object('clockKind','tool_envelope'))" > /dev/null
query ranking other-clocks | jq -e '.Rank == [null] and .["Ranking state"] == ["Only tool-envelope or CI-step clocks measured"]
  and (.["Measured clocks"][0] | fromjson) == [{clock:"ci_step",timed:1},{clock:"tool_envelope",timed:2}]
  and (.["Measured clocks by source"][0] | fromjson) == [
    {source:"codex_history",clock:"tool_envelope",timed:1},
    {source:"github_history",clock:"ci_step",timed:1},
    {source:"github_history",clock:"tool_envelope",timed:1}]
  and (.["Next diagnostic"][0] | contains("Delivery critical path on Plow overview"))' > /dev/null
verify_mcp ranking other-clocks
sql -c 'DELETE FROM plow_read.invocations WHERE snapshot_id = 42' > /dev/null
query source pinned | jq -e '[.Field,.Value] | transpose | any(.[0] == "Source receipts"
  and (.[1] | fromjson | .[0].eventId) == "fixture-event-C")' > /dev/null
verify_mcp source pinned
query source unselected "''" "" | jq -e '.Field == ["Selection"] and .Value == ["Open an invocation to view its source evidence."]' > /dev/null

compose up -d --no-build --wait --wait-timeout 90
[[ $(compose port grafana-etl 3000) == "$endpoint" ]]
query source reapplied | jq -e '[.Field,.Value] | transpose | any(.[0] == "Source receipts"
  and (.[1] | fromjson | .[0].eventId) == "fixture-event-C")' > /dev/null

source dashboard/enablement/overview-proof.sh
PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp bash dashboard/enablement/verify.sh --mcp-status -p "$project" -f "$job/compose.yaml" |
  jq -e '. == {status:"connected",dashboardUid:"plow-time-tokens",provisioned:true}' > /dev/null
PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-overview \
  node dashboard/enablement/grafana-mcp.ts "$job/overview-critical-path-wide-request.json" \
  "$job/overview-critical-path-wide.json" "$job/overview-critical-path-wide-mcp.json" \
  --ignore-query-stats -p "$project" -f "$job/compose.yaml"

api "$origin/api/dashboards/uid/plow-health" > "$job/plow-health.json"
jq -e '.meta.provisioned and any(.dashboard.panels[]; .datasource.uid == "plow-collection-status")' "$job/plow-health.json" > /dev/null
overview_query plow-health 16 health-recent | jq -e --argjson start "$trace_start" --argjson cutoff "$critical_cutoff" '
  .Output == ["Overview","Runtime ranking","Thread traces"] and .Freshness == ["Recent","Recent","Recent"]
  and .Coverage == ["Partial","Complete","Complete"] and .Snapshot == ["63","42",null]
  and all(.["Source cutoff"][]; type == "number") and all(.Published[]; type == "number")
  and .["Source cutoff"][2] == $cutoff and .["Trace window start (UTC)"] == [null,null,$start]
  and .["Trace source partial"] == [null,null,false] and .["CI source partial"] == [null,null,false]
  and .["Unlinked Codex records"] == [null,null,0]
' > /dev/null
sql -c 'UPDATE plow_read.thread_trace_publication SET ci_partial = true, unlinked_codex = 3' > /dev/null
overview_query plow-health 16 health-trace-partial | jq -e '
  .Freshness[2] == "Recent" and .Coverage[2] == "Partial"
  and .["Trace source partial"][2] == false and .["CI source partial"][2] == true and .["Unlinked Codex records"][2] == 3
' > /dev/null
PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-health \
  node dashboard/enablement/grafana-mcp.ts "$job/health-trace-partial-request.json" \
  "$job/health-trace-partial.json" "$job/health-trace-partial-mcp.json" \
  --ignore-query-stats -p "$project" -f "$job/compose.yaml"
sql -c 'UPDATE plow_read.thread_trace_publication SET window_start_ms = window_start_ms - 3600000, cutoff_ms = cutoff_ms - 3600000' > /dev/null
overview_query plow-health 16 health-trace-stale | jq -e '.Freshness[2] == "Stale" and .Coverage[2] == "Partial"' > /dev/null
sql -c 'DELETE FROM plow_read.snapshots WHERE snapshot_id = 42; DELETE FROM plow_read.overview_snapshots' > /dev/null
sql -c 'DELETE FROM plow_read.thread_trace_publication' > /dev/null
overview_query plow-health 16 health-missing-and-stale | jq -e '
  .Freshness == ["No publication","Stale","No publication"] and .Coverage == ["Unknown","Partial","Unknown"]
  and .Snapshot == [null,"41",null] and .["Source cutoff"][0] == null and .Published[0] == null
  and .["Source cutoff"][2] == null and .Published[2] == null
  and .["Trace window start (UTC)"][2] == null and .["Trace source partial"][2] == null
  and .["CI source partial"][2] == null and .["Unlinked Codex records"][2] == null
' > /dev/null
printf 'Grafana Viewer matched recent, missing and stale pipeline publications.\n'
cleanup
trap - EXIT
PLOW_DEMO_GRAFANA_IMAGE="$PLOW_ETL_GRAFANA_IMAGE" bash dashboard/enablement/demo/verify.sh
