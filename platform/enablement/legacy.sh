set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
export PLOW_LGTM_WORKDIR
PLOW_LGTM_WORKDIR=$(mktemp -d /tmp/apparent-dev-plow-lgtm-XXXXXX)
job=${PLOW_LGTM_WORKDIR##*-}
assembly=(-f platform/legacy/compose.yaml -p "plow-lgtm-${job,,}")
compose() { docker compose "${assembly[@]}" "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs > "$PLOW_LGTM_WORKDIR/compose.log" 2>&1 || true
    tail -80 "$PLOW_LGTM_WORKDIR/compose.log" >&2
    printf 'LGTM check failed: %s\n' "$PLOW_LGTM_WORKDIR" >&2
  fi
  compose down --volumes > "$PLOW_LGTM_WORKDIR/cleanup.log" 2>&1
}
trap cleanup EXIT

node extract/enablement/fixtures/fixture.ts "$PLOW_LGTM_WORKDIR"
compose config -q
compose config --format json | jq -e '
  all(.services.alloy.volumes[]; (.target | startswith("/run/plow/host-proc/") | not))
' >/dev/null
compose run --rm --no-deps alloy validate --stability.level=public-preview /etc/alloy/config.alloy
compose up -d --build --wait --wait-timeout 90 loki tempo mimir alloy

loki=$(compose port loki 3100)
tempo=$(compose port tempo 3200)
mimir=$(compose port mimir 9009)
alloy=$(compose port alloy 4318)
for endpoint in "$loki" "$tempo" "$mimir" "$alloy"; do
  [[ $endpoint == 127.0.0.1:* ]]
done
query() {
  local selector='{plow_source=~"codex_history|t3"}'
  curl -fsSG --max-time 15 --retry 2 --retry-max-time 35 -H 'X-Scope-OrgID: plow-fixture' -H 'X-Loki-Response-Encoding-Flags: categorize-labels' \
    --data-urlencode "query=${1:-$selector}" \
    --data-urlencode 'start=2025-06-03T11:59:00Z' --data-urlencode 'end=2025-06-03T12:01:00Z' \
    "http://$loki/loki/api/v1/query_range"
}
received() {
  curl -fsS --max-time 5 "http://$loki/metrics" |
    awk '/^loki_distributor_lines_received_total\{format="otlp".*tenant="plow-fixture"/ { print $NF }'
}
await_lines() {
  for ((attempt=0; attempt<30; attempt++)); do
    count=$(received || true)
    if [[ $count == "$1" ]]; then return; fi
    sleep 1
  done
  printf 'Expected %s OTLP records, got %s\n' "$1" "${count:-none}" >&2
  return 1
}

await_lines 4
expected=$(jq -csS 'sort_by(.kind, .eventId)' "$PLOW_LGTM_WORKDIR"/spool/*.jsonl)
read_history() {
  local observed
  for ((attempt=0; attempt<5; attempt++)); do
    if query > "$PLOW_LGTM_WORKDIR/loki.json" &&
      observed=$(jq -ceS '[.data.result[].values[][1] | fromjson] | sort_by(.kind, .eventId)' "$PLOW_LGTM_WORKDIR/loki.json") &&
      [[ $observed == "$expected" ]]; then return; fi
    sleep 1
  done
  printf 'Loki history fixture mismatch\n' >&2
  return 1
}
read_history
jq -e '
  ([.data.result[].stream.plow_source] | sort | unique) == ["codex_history", "t3"]
  and all(.data.result[].values[];
    (.[1] | fromjson) as $record |
    (.[2].structuredMetadata) as $metadata |
    ((.[0] | tonumber) == (($record.timestampMs // $record.run.completedMs) * 1000000))
    and (($metadata.observed_timestamp | tonumber) > (.[0] | tonumber))
    and ($metadata.session_id == ($record.sessionId // $record.run.sessionId))
    and ($metadata.event_id == $record.eventId)
    and ($metadata.call_id == $record.callId)
    and ($metadata.run_id == $record.run.id)
  )
' "$PLOW_LGTM_WORKDIR/loki.json"
[[ $(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "http://$loki/loki/api/v1/labels") == 401 ]]

query '{plow_source="t3"} | json plow_kind="kind", plow_run_id="run.id" | plow_kind="t3_run" | plow_run_id="fixture-run"' |
  jq -e '[.data.result[].values[][1] | fromjson | .run.id] == ["fixture-run"]'
query '{plow_source="codex_history"} | json plow_session_id="sessionId" | plow_session_id="fixture-session"' |
  jq -e '[.data.result[].values[][1] | fromjson | .sessionId] == ["fixture-session", "fixture-session", "fixture-session"]'

trace_id=11111111111111111111111111111111
now_ns=$(date +%s)000000000
end_ns=$((now_ns + 100000000))
jq -nc --arg trace "$trace_id" --arg start "$now_ns" --arg end "$end_ns" '
  {resourceSpans:[{resource:{attributes:[{key:"private",value:{stringValue:"fixture-live-canary"}}]},
    scopeSpans:[{scope:{name:"fixture-live-canary"},spans:[{
      traceId:$trace, spanId:"2222222222222222", name:"codex.sampling",
      startTimeUnixNano:$start, endTimeUnixNano:$end,
      attributes:[{key:"conversation.id",value:{stringValue:"11111111-1111-1111-1111-111111111111"}},
        {key:"private",value:{stringValue:"fixture-live-canary"}}],
      events:[{timeUnixNano:$end,name:"fixture-live-canary",
        attributes:[{key:"private",value:{stringValue:"fixture-live-canary"}}]}]
    }]}]}]}
' > "$PLOW_LGTM_WORKDIR/trace-request.json"
curl -fsS --retry 8 --retry-connrefused --max-time 5 -H 'Content-Type: application/json' \
  --data-binary @"$PLOW_LGTM_WORKDIR/trace-request.json" "http://$alloy/v1/traces" > "$PLOW_LGTM_WORKDIR/trace-receipt.json"
await_query() {
  local url=$1 predicate=$2 output=$3
  for ((attempt=0; attempt<30; attempt++)); do
    if curl -fsS --max-time 5 "$url" > "$output" 2>/dev/null &&
      jq -e "$predicate" "$output" > /dev/null; then return; fi
    sleep 1
  done
  printf 'Backend fixture query failed: %s\n' "$url" >&2
  return 1
}
await_query "http://$tempo/api/traces/$trace_id" 'any(.. | objects; .name? == "codex.sampling")' \
  "$PLOW_LGTM_WORKDIR/tempo.json"
if grep -Fq fixture-live-canary "$PLOW_LGTM_WORKDIR/tempo.json"; then
  printf 'Private fixture marker reached Tempo\n' >&2
  exit 1
fi
await_query "http://$mimir/prometheus/api/v1/query?query=up%7Bjob%3D%22plow-collection-alloy%22%7D" \
  'any(.data.result[]; (.value[1]|tonumber)==1)' \
  "$PLOW_LGTM_WORKDIR/mimir.json"
curl -fsSG --max-time 4 --data-urlencode 'query={__name__=~"node_cpu_seconds_total|node_memory_.*"}' \
  "http://$mimir/prometheus/api/v1/query" > "$PLOW_LGTM_WORKDIR/mimir-host.json"
jq -e '.status == "success" and .data.result == []' "$PLOW_LGTM_WORKDIR/mimir-host.json" >/dev/null

before=$(compose ps -q)
compose up -d --wait --wait-timeout 90 loki tempo mimir alloy
[[ $(compose ps -q) == "$before" ]]
source platform/enablement/deploy/alloy.sh
before_alloy=$(compose ps -q alloy)
refresh_alloy compose
[[ $(compose ps -q alloy) == "$before_alloy" ]]
cp extract/alloy/config.txt "$PLOW_LGTM_WORKDIR/older-alloy.txt"
printf '\n// Prior release fixture\n' >> "$PLOW_LGTM_WORKDIR/older-alloy.txt"
cat > "$PLOW_LGTM_WORKDIR/older-alloy.yaml" <<YAML
services:
  alloy:
    volumes:
      - "$PLOW_LGTM_WORKDIR/older-alloy.txt:/etc/alloy/config.alloy:ro"
YAML
PLOW_TEMPO_ALLOY_PORT=${alloy##*:} compose -f "$PLOW_LGTM_WORKDIR/older-alloy.yaml" \
  up -d --no-deps --wait --wait-timeout 90 alloy
older_alloy=$(compose ps -q alloy)
refresh_alloy compose
updated_alloy=$(compose ps -q alloy)
[[ $updated_alloy != "$older_alloy" && $(compose port alloy 4318) == "$alloy" ]]
refresh_alloy compose
[[ $(compose ps -q alloy) == "$updated_alloy" ]]
head -n 1 "$PLOW_LGTM_WORKDIR/spool/codex.jsonl" >> "$PLOW_LGTM_WORKDIR/spool/codex.jsonl"
await_lines 5
query > "$PLOW_LGTM_WORKDIR/loki-replay.json"
replayed=$(jq -ceS '[.data.result[].values[][1] | fromjson] | unique | sort_by(.kind, .eventId)' "$PLOW_LGTM_WORKDIR/loki-replay.json")
[[ $replayed == "$expected" ]]

mkdir -p "$PLOW_LGTM_WORKDIR/spool/t3"
end_ms=$(( $(date +%s) * 1000 - 1000 ))
old_ms=$(( end_ms - 3 * 86400000 ))
jq -nc --argjson end "$end_ms" '
  {kind:"t3_coverage",eventId:"history-checkpoint",timestampMs:$end,observedMs:$end,status:"idle"}
' > "$PLOW_LGTM_WORKDIR/spool/t3/current.jsonl"
t3_history() {
  curl -fsSG --max-time 6 -H 'X-Scope-OrgID: plow-fixture' -H 'X-Loki-Response-Encoding-Flags: categorize-labels' \
    --data-urlencode 'query={plow_source="t3_history"}' --data-urlencode "start=${old_ms}000000" \
    --data-urlencode "end=$((end_ms + 300000))000000" "http://$loki/loki/api/v1/query_range"
}
await_history() {
  local predicate=$1 file=$2
  for ((attempt=0; attempt<15; attempt++)); do
    if t3_history > "$file" && jq -e "$predicate" "$file" >/dev/null; then return; fi
    sleep 1
  done
  return 1
}
await_history '([.data.result[].values[]]|length)==1' "$PLOW_LGTM_WORKDIR/activity-current.json"
jq -nrc --argjson old "$old_ms" --argjson end "$end_ms" '
  def run($id;$thread;$r;$s;$e): {kind:"t3_activity_run",eventId:$id,timestampMs:$e,revisionMs:$e,observedMs:$end,
    run:{id:$id,threadId:$thread,sessionId:"",requestedMs:$r,startedMs:$s,completedMs:$e}};
  "{\"private\":\"fixture-transport-canary\"}}",
  run("old";"other";$old - 9000;$old - 5000;$old),
  run("recent";"thread-a";$end - 3604000;$end - 3602000;$end - 3600000)
' > "$PLOW_LGTM_WORKDIR/activity-runs.jsonl"
cp "$PLOW_LGTM_WORKDIR/activity-runs.jsonl" "$PLOW_LGTM_WORKDIR/spool/t3/range.jsonl"
await_history '([.data.result[].values[]]|length)==3' "$PLOW_LGTM_WORKDIR/activity-loki.json"
jq -e '([.data.result[].values[]]|length) == 3 and (.data.result|length)==3 and
  all(.data.result[]; .stream.plow_hour as $hour | all(.values[]; (.[0]|tonumber/3600000000000|floor|tostring)==$hour))' \
  "$PLOW_LGTM_WORKDIR/activity-loki.json"
printf 'Verified Alloy, Loki, Tempo and Mimir. Evidence: %s\n' "$PLOW_LGTM_WORKDIR"
