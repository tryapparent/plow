set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")/../../.."
export PLOW_LGTM_WORKDIR=$(mktemp -d /tmp/apparent-dev-plow-access-XXXXXX)
job=${PLOW_LGTM_WORKDIR##*-}
project="plow-access-${job,,}"
export PLOW_ACCESS_IMAGE="$project:local"
export PLOW_TAILNET_ORIGIN=https://candidate.example.ts.net:19480
export PLOW_ETL_STORAGE_NETWORK="$project-storage"
export PLOW_PG_ADMIN_FILE="$PLOW_LGTM_WORKDIR/postgres-admin"
export PLOW_PG_WRITER_FILE="$PLOW_LGTM_WORKDIR/postgres-writer"
export PLOW_PG_READER_FILE="$PLOW_LGTM_WORKDIR/postgres-reader"
export PLOW_OVERVIEW_READER_FILE="$PLOW_PG_READER_FILE"
assembly=(-p "$project" -f platform/legacy/compose.yaml -f dashboard/access/enablement/compose.yaml
  -f dashboard/enablement/deploy/overview.compose.yaml -f "$PLOW_LGTM_WORKDIR/storage.yaml")
cat > "$PLOW_LGTM_WORKDIR/storage.yaml" <<YAML
services:
  grafana:
    environment: &go_fixture
      GOMAXPROCS: "2"
  loki:
    environment: *go_fixture
  alloy:
    environment: *go_fixture
  tempo:
    environment: *go_fixture
  mimir:
    environment: *go_fixture
  postgres:
    extends:
      file: "$PWD/load/enablement/deploy/postgres.compose.yaml"
      service: postgres
    volumes: !reset []
    secrets: [plow_pg_admin, plow_pg_writer, plow_pg_reader]
    networks: [plow_overview_storage]
networks:
  plow_overview_storage:
    external: false
secrets:
  plow_pg_admin:
    file: "$PLOW_PG_ADMIN_FILE"
  plow_pg_writer:
    file: "$PLOW_PG_WRITER_FILE"
  plow_pg_reader:
    file: "$PLOW_PG_READER_FILE"
YAML
compose() {
  docker compose "${assembly[@]}" "$@"
}
cleanup() {
  status=$?
  rm -f "$PLOW_LGTM_WORKDIR/mcp/token" "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" "$PLOW_LGTM_WORKDIR/grafana-password"
  if (( status != 0 )); then compose logs > "$PLOW_LGTM_WORKDIR/compose.log" 2>&1 || true; fi
  compose down --volumes > "$PLOW_LGTM_WORKDIR/cleanup.log" 2>&1
  printf 'Synthetic access check status %s. Evidence in %s\n' "$status" "$PLOW_LGTM_WORKDIR"
}
trap cleanup EXIT

mkdir -m 0777 "$PLOW_LGTM_WORKDIR/access-grafana"
for file in "$PLOW_LGTM_WORKDIR/grafana-password" "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE"; do
  openssl rand -hex 24 > "$file"
  chmod 444 "$file"
done

api=http://localhost/app/api
grafana_admin() {
  curl -fsS --max-time 15 --unix-socket "$PLOW_LGTM_WORKDIR/access-grafana/grafana.sock" \
    --netrc-file <(printf 'default login admin password %s\n' "$(cat "$PLOW_LGTM_WORKDIR/grafana-password")") "$@"
}

retired=(plow-activity plow-run-breakdown plow-collection-health plow-codex-traces plow-codex-trace)
mkdir "$PLOW_LGTM_WORKDIR/retiring-dashboards"
for uid in "${retired[@]}"; do
  jq -nc --arg uid "$uid" '{uid:$uid,title:$uid,panels:[]}' > "$PLOW_LGTM_WORKDIR/retiring-dashboards/$uid.json"
done
retired_runtime=(plow-overview plow-pr-cycle-time plow-runtime-ranking)
retired_ci=(plow-ci-verifier-clock plow-ci-recovery-evidence plow-ci-investigation-coverage plow-ci-file-revisits)
cp -R dashboard/dashboards "$PLOW_LGTM_WORKDIR/previous-dashboards"
cp dashboard/fixtures/archived-dashboards/*.json "$PLOW_LGTM_WORKDIR/previous-dashboards/"
for uid in "${retired_ci[@]}"; do
  jq -nc --arg uid "$uid" '{uid:$uid,title:$uid,panels:[]}' \
    > "$PLOW_LGTM_WORKDIR/previous-dashboards/Drill-downs/$uid.json"
done
jq '
  (.templating.list[] | select(.name == "traceId").datasource) =
    {uid:"plow-agent-observability",type:"plow-agent-observability-datasource"}
' "$PLOW_LGTM_WORKDIR/previous-dashboards/plow-thread-details.json" \
  > "$PLOW_LGTM_WORKDIR/retiring-dashboards/plow-thread-details.json"
rm "$PLOW_LGTM_WORKDIR/previous-dashboards/plow-thread-details.json"
cat > "$PLOW_LGTM_WORKDIR/retiring-provider.yaml" <<'YAML'
apiVersion: 1
providers:
  - name: Plow
    type: file
    options:
      path: /opt/plow/retiring-dashboards
YAML
cat > "$PLOW_LGTM_WORKDIR/retiring-datasources.yaml" <<'YAML'
apiVersion: 1
datasources:
  - name: Plow Agent Observability
    uid: plow-agent-observability
    type: testdata
  - name: Mimir
    uid: plow-mimir
    type: prometheus
YAML
cat > "$PLOW_LGTM_WORKDIR/retiring.yaml" <<YAML
services:
  grafana:
    volumes:
      - $PLOW_LGTM_WORKDIR/previous-dashboards:/opt/plow/etl-dashboards:ro
      - $PLOW_LGTM_WORKDIR/retiring-dashboards:/opt/plow/retiring-dashboards:ro
      - $PLOW_LGTM_WORKDIR/retiring-provider.yaml:/opt/plow/provisioning/dashboards/old.yaml:ro
      - $PLOW_LGTM_WORKDIR/retiring-datasources.yaml:/opt/plow/provisioning/datasources/retired.yaml:ro
YAML

compose config --quiet
compose up -d --wait --wait-timeout 90 postgres
sql() { compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U postgres -d plow "$@"; }
sql < dashboard/fixtures/runtime.sql > "$PLOW_LGTM_WORKDIR/seed.log"
sql < dashboard/fixtures/overview.sql >> "$PLOW_LGTM_WORKDIR/seed.log"
sql < load/postgres/migrations/pr-cycle-time/021-pr-cycle-time-hour-view.sql >> "$PLOW_LGTM_WORKDIR/seed.log"
sql <<'SQL' >> "$PLOW_LGTM_WORKDIR/seed.log"
INSERT INTO plow_read.pr_cycle_time (day_utc, hours, partial)
VALUES (date_trunc('day', now(), 'UTC'), jsonb_build_array(jsonb_build_object(
  'hourMs', extract(epoch FROM date_trunc('hour', now()))::bigint * 1000, 'mergedCount', 20
)), false);
SQL
sql -c "ALTER ROLE plow_dashboard PASSWORD '$(cat "$PLOW_PG_READER_FILE")'" > /dev/null
compose build grafana-mcp
build=(--build)
if [[ ${PLOW_VERIFY_PREPARED_IMAGES:-} == 1 ]]; then
  export PLOW_ACCESS_IMAGE=plow-ci-grafana:local
  build=(--no-build)
fi
compose -f "$PLOW_LGTM_WORKDIR/retiring.yaml" up -d "${build[@]}" --wait --wait-timeout 120 loki grafana
for uid in "${retired[@]}" "${retired_runtime[@]}" plow-thread-details; do
  grafana_admin "$api/dashboards/uid/$uid" | jq -e '.meta.provisioned' > /dev/null
done
for uid in plow-agent-observability plow-mimir; do
  grafana_admin "$api/datasources/uid/$uid" > /dev/null
done

now=$(date +%s%3N)
export PLOW_SOURCE_VOLUME_END=$((now / 3600000 * 3600000))
loki=$(compose port loki 3100)
[[ $loki == 127.0.0.1:* ]]
jq -nc --argjson end "$PLOW_SOURCE_VOLUME_END" '
  def record($minutes): [(($end - $minutes * 60000 | tostring) + "000000"), "{}"];
  {streams: [
    {stream:{plow_source:"codex_history", fixture:"live"}, values:[record(90), record(30)]},
    {stream:{plow_source:"codex_history", fixture:"backfill"}, values:[record(89)]},
    {stream:{plow_source:"github_history"}, values:[record(88), record(31), record(29)]}
  ]}
' | curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @- "http://$loki/loki/api/v1/push"
jq -nc --argjson end "$PLOW_SOURCE_VOLUME_END" '
  {streams:[{stream:{plow_source:"other_tenant"}, values:[[(($end - 1800000 | tostring) + "000000"), "{}"]]}]}
' | curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-collection-health' -H 'Content-Type: application/json' \
  --data-binary @- "http://$loki/loki/api/v1/push"
mkdir -p "$PLOW_LGTM_WORKDIR/spool/health"
jq -nc --argjson now "$now" '
  def report($collector; $lane; $observed; $status; $success; $count):
    {kind:"collector_health",schemaVersion:1,collector:$collector,scope:"fixture",lane:$lane,
     status:$status,observedMs:$observed,lastSuccessMs:$success,ingestedRecords:$count};
  report("t3"; "live"; $now-5000; "working"; $now-6000; 10),
  report("t3"; "live"; $now-4000; "retrying"; null; null),
  report("t3"; "backfill"; $now-3000; "idle"; $now-5000; 0),
  report("github"; "live"; $now-2000; "idle"; $now-3000; 17),
  report("github"; "backfill"; $now-1000; "working"; $now-2000; 23)
' > "$PLOW_LGTM_WORKDIR/spool/health/fixture.jsonl"
compose up -d --no-build --wait --wait-timeout 120 alloy grafana
assert_retired() {
  local uid
  for uid in "${retired[@]}" "${retired_runtime[@]}" "${retired_ci[@]}"; do
    [[ $(grafana_admin "$api/dashboards/uid/$uid" --no-fail -o /dev/null -w '%{http_code}') == 404 ]]
  done
  for uid in plow-agent-observability plow-mimir; do
    [[ $(grafana_admin "$api/datasources/uid/$uid" --no-fail -o /dev/null -w '%{http_code}') == 404 ]]
  done
  grafana_admin "$api/dashboards/uid/plow-thread-details" |
    jq -e '.meta.provisioned and .meta.folderId == 0 and
      any(.dashboard.templating.list[]; .datasource.uid == "plow-thread-trace")' > /dev/null
}
assert_retired
first=$(compose ps -q grafana)
[[ -z $(docker inspect --format '{{range .NetworkSettings.Ports}}{{if .}}{{.}}{{end}}{{end}}' "$first") ]]
node --test dashboard/access/access.test.mjs
compose up -d --no-build --wait --wait-timeout 120 alloy grafana
assert_retired
[[ "$first" == "$(compose ps -q grafana)" ]]
PLOW_ACCESS_REAPPLY=1 node --test dashboard/access/access.test.mjs
printf 'Candidate startup and reapply retained the Grafana container, Viewer and fixture query.\n'

export PLOW_MCP_TOKEN_FILE="$PLOW_LGTM_WORKDIR/mcp/token"
mkdir -m 0700 "$(dirname "$PLOW_MCP_TOKEN_FILE")"
account=$(grafana_admin "$api/serviceaccounts" -H 'Content-Type: application/json' \
  --data '{"name":"plow-fixture-mcp","role":"Viewer"}' | jq -er '.id | numbers')
umask 077
grafana_admin "$api/serviceaccounts/$account/tokens" -H 'Content-Type: application/json' \
  --data '{"name":"verification","secondsToLive":300}' | jq -er .key > "$PLOW_MCP_TOKEN_FILE"
chmod 0444 "$PLOW_MCP_TOKEN_FILE"
framing_sql="SELECT repeat('fixture' || chr(10) || '\"quoted\"' || chr(92) || '雪', 8192) || 'end' AS payload"
grafana_admin "$api/datasources/uid/plow-runtime-postgres" | jq -ce --arg sql "$framing_sql" '
  {datasource:{uid,type},format:"table",rawQuery:true} as $target |
  {from:"now-24h",to:"now",queries:[
    ($target + {refId:"A",rawSql:"SELECT merged_count FROM plow_read.pr_cycle_time_by_hour"}),
    ($target + {refId:"B",rawSql:$sql})]}
' > "$PLOW_LGTM_WORKDIR/query.json"
grafana_admin "$api/ds/query" --fail-with-body -H 'Content-Type: application/json' \
  --data-binary "@$PLOW_LGTM_WORKDIR/query.json" > "$PLOW_LGTM_WORKDIR/direct.json"
jq -e '(.results.A.frames[0].data.values[0] | index(20) != null)
  and (.results.B.frames[0].data.values[0][0] | utf8bytelength > 131072)' \
  "$PLOW_LGTM_WORKDIR/direct.json" > /dev/null
bash dashboard/enablement/verify.sh --mcp-probe "$PLOW_LGTM_WORKDIR/query.json" \
  "$PLOW_LGTM_WORKDIR/direct.json" "$PLOW_LGTM_WORKDIR/mcp.json" --exact-repeat \
  "${assembly[@]}"
rm -- "$PLOW_MCP_TOKEN_FILE"
