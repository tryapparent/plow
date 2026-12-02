api "$origin/api/search?type=dash-db" > "$job/timeline-search.json"
time_dashboard=$(jq -er '.[] | select(.uid == "plow-time-tokens" and .title == "plow").uid' "$job/timeline-search.json")
details_dashboard=$(jq -er '.[] | select(.title == "Plow Thread Details").uid' "$job/timeline-search.json")
health_dashboard=$(jq -er '.[] | select(.title == "Plow health").uid' "$job/timeline-search.json")
api "$origin/api/dashboards/uid/$time_dashboard" > "$job/timeline-discovery.json"
api "$origin/api/dashboards/uid/$details_dashboard" > "$job/timeline-details.json"
api "$origin/api/dashboards/uid/$health_dashboard" > "$job/timeline-health.json"

jq -e --arg from "$((cutoff-86400000))" --arg to "$cutoff" '
  .dashboard | .description as $description |
  ($description | capture("saved (?<title>Thread activity · Last 2 hours) target \\(panel (?<id>[0-9]+)\\)")) as $saved |
  select($description | contains("view=threadTrace and threadId from Thread key") and contains("runKey from Run key")) |
  {from:$from,to:$to,queries:[
    .panels[] | select(.id == ($saved.id|tonumber) and .title == $saved.title) | .targets[0]
  ]} | select(.queries | length == 1)
' "$job/timeline-discovery.json" > "$job/timeline-query.json"
api --json @"$job/timeline-query.json" "$origin/api/ds/query" > "$job/timeline-frame.json"
timeline_metadata() {
  db "SELECT json_build_array(window_start_ms, cutoff_ms, floor(extract(epoch FROM published_at)*1000)::bigint,
    CASE WHEN partial THEN 'Partial' ELSE 'Complete' END, partial) FROM plow_read.timeline_publication"
}
published_timeline=$(timeline_metadata)
jq -e --argjson publication "$published_timeline" --argjson cutoff "$cutoff" '
  .results.A | select(.status == 200) | .frames[0] |
  ([.schema.fields[].name] == ["time","timeend","Thread key","Run key","Thread","Classification",
    "Window start (UTC)","Source cutoff (UTC)","Published (UTC)","Coverage","Timeline partial"])
  and ($publication[0:2] == [$cutoff-7200000,$cutoff])
  and (.data.values | transpose | length > 0 and all(.[];
    .[0] >= $publication[0] and .[1] <= $publication[1] and .[0] < .[1] and .[6:] == $publication))
' "$job/timeline-frame.json" >/dev/null
jq -e --argjson clock "$((start+12000))" '
  .results[] | .frames[0] |
  (.schema.fields | map(.name)) as $names |
  first(.data.values | transpose[] | [ $names, . ] | transpose | map({key:.[0],value:.[1]}) | from_entries |
    select(.["Thread key"] == "fixture:thread-selected" and .time <= $clock and .timeend > $clock))
' "$job/timeline-frame.json" > "$job/timeline-band.json"
jq -e --argjson cutoff "$cutoff" '
  {from:($cutoff-7200000|tostring),to:($cutoff|tostring),queries:[
    .dashboard.panels[] | select(.id == 16 and (.title | contains("Published outputs"))) | .targets[0]
  ]} | select(.queries | length == 1)
' "$job/timeline-health.json" > "$job/timeline-health-query.json"
api --json @"$job/timeline-health-query.json" "$origin/api/ds/query" > "$job/timeline-health-frame.json"
jq -e --slurpfile band "$job/timeline-band.json" --slurpfile health "$job/timeline-health-frame.json" '
  ($health[0].results.A.frames[0] |
    (.schema.fields | map(.name)) as $names |
    .data.values | transpose[] | select(.[0] == "Thread traces") |
    [ $names, . ] | transpose | map({key:.[0],value:.[1]}) | from_entries
  ) as $trace |
  $band[0] as $band |
  ([$band.time, $trace["Trace window start (UTC)"]] | max) as $from |
  ([$band.timeend, $trace["Source cutoff"]] | min) as $to |
  select($from < $to) |
  {from:($from|tostring),to:($to|tostring),queries:[{
    refId:"A",view:"threadTrace",threadId:$band["Thread key"],runKey:$band["Run key"],
    datasource:(.dashboard.templating.list[] | select(.name == "traceId").datasource)
  }]}
' "$job/timeline-details.json" > "$job/timeline-exact.json"
api --json @"$job/timeline-exact.json" "$origin/api/ds/query" > "$job/timeline-exact-result.json"
band_trace=$(jq -er '.results.A.frames[0] |
  select([.schema.fields[].name][0:2] == ["Trace ID", "Coverage"]) |
  select(.data.values[1][0] | startswith("Published through ")) |
  .data.values[0][0] | select(test("^[a-f0-9]{32}$"))
' "$job/timeline-exact-result.json")
jq -e --slurpfile lookup "$job/timeline-exact.json" --arg trace "$band_trace" '
  $lookup[0] | .queries = [{refId:"A",queryType:"traceId",query:$trace,
    datasource:(input | .dashboard.panels[] | select(.type == "traces").datasource)}]
' "$job/timeline-exact.json" "$job/timeline-details.json" > "$job/timeline-tempo-query.json"
api --json @"$job/timeline-tempo-query.json" "$origin/api/ds/query" > "$job/timeline-tempo-frame.json"
jq -e '
  .results.A.frames[0] | (.schema.fields | map(.name) | index("tags")) as $tags |
  .data.values[$tags] | map(map({key,value}) | from_entries) |
  any(.["plow.source"] == "codex_history" and .["plow.evidence.id"] == "call-local") and
  any(.["plow.run.key"] == "run:fixture-run") and all(.["plow.evidence.id"] != "fixture:run-2")
' "$job/timeline-tempo-frame.json" >/dev/null

jq '.queries[0].runKey = "run:missing"' "$job/timeline-exact.json" > "$job/timeline-unavailable.json"
status=$(curl -sS --max-time 20 -H "Authorization: Bearer $token" --json @"$job/timeline-unavailable.json" \
  -o "$job/timeline-unavailable-result.json" -w '%{http_code}' "$origin/api/ds/query")
[[ $status == 400 || $status == 404 ]]
jq -e '.results.A.error | contains("No measured spans")' "$job/timeline-unavailable-result.json" >/dev/null
printf 'Verified Viewer search, saved timeline target, bounded exact run, native Tempo source evidence, and unavailable run.\n'

jq --arg from "$start" --arg to "$((start+110000))" '.from=$from | .to=$to' \
  "$job/timeline-exact.json" > "$job/exact-run.json"
api -H 'Content-Type: application/json' --data-binary @"$job/exact-run.json" "$origin/api/ds/query" > "$job/exact-run-result.json"
run_trace=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/exact-run-result.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$run_trace" > "$job/exact-run-tempo.json"
jq -e '
  [.batches[].scopeSpans[].spans[]] as $spans |
  ([ $spans[] | select(.name == "Agent run") ] | length == 1) and
  any($spans[].attributes[]; .key == "plow.run.key" and .value.stringValue == "run:fixture-run") and
  any($spans[].attributes[]; .key == "plow.evidence.id" and .value.stringValue == "call-local") and
  all($spans[].attributes[]; .key != "plow.evidence.id" or .value.stringValue != "fixture:run-2")
' "$job/exact-run-tempo.json" > /dev/null
jq '.queries[0] |= (.threadId="fixture:observed-running" | .runKey="run:observed-running")' \
  "$job/lookup.json" > "$job/running-lookup.json"
api -H 'Content-Type: application/json' --data-binary @"$job/running-lookup.json" "$origin/api/ds/query" > "$job/running-result.json"
running_trace=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/running-result.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$running_trace" | jq -e \
  --arg from "$((start+95000))000000" --arg to "$((start+103000))000000" '
  any(.batches[].scopeSpans[].spans[]; .name == "Agent run · last seen running"
    and .startTimeUnixNano == $from and .endTimeUnixNano == $to)
' >/dev/null

jq -e '
  .dashboard.panels[] | select(.id == 1) | .description |
  contains("publication coverage flags") and
  contains("count covers the whole selected thread in that publication") and
  contains("publication-wide count of unlinked Codex records")
' "$job/dashboard.json" > /dev/null

jq --arg from "$((start+46010))" --arg to "$((start+46020))" \
  '.from=$from | .to=$to' "$job/exact-run.json" > "$job/exact-narrow.json"
jq '.queries[0].threadId = "fixture:critical-a"' "$job/lookup.json" > "$job/zero-unknown.json"
for lookup in exact-narrow zero-unknown; do
  api --json @"$job/$lookup.json" "$origin/api/ds/query" > "$job/$lookup-result.json"
  trace_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/$lookup-result.json")
  curl -fsS --max-time 10 "http://$tempo/api/traces/$trace_id" > "$job/$lookup-tempo.json"
done

jq -es '
  map(.results.A.frames[0] |
    select([.schema.fields[].name][0:2] == ["Trace ID", "Coverage"]) | .data.values[1][0]) |
  length == 4 and
  (.[0] | endswith("Records with unknown timing across this published thread: 2.")) and
  .[0] == .[1] and .[0] == .[2] and
  (.[3] | startswith("Published through ") and (contains("unknown timing") | not))
' "$job/first.json" "$job/exact-run-result.json" "$job/exact-narrow-result.json" "$job/zero-unknown-result.json" > /dev/null

for lookup in exact-run exact-narrow zero-unknown; do
  count=2
  if [[ $lookup == zero-unknown ]]; then count=0; fi
  jq -e --arg count "$count" '
    [.batches[].scopeSpans[].spans[] | select(.name == "Thread activity")] |
    length == 1 and any(.[0].attributes[]; .key == "plow.evidence.unknown_timing" and .value.stringValue == $count)
  ' "$job/$lookup-tempo.json" > /dev/null
done

jq -e --argjson start "$start" '
  [.batches[].scopeSpans[].spans[]] as $spans |
  def has($key; $value): any(.attributes[]; .key == $key and .value.stringValue == $value);
  first($spans[] | select(.name == "Thread activity" and has("plow.run.key"; "run:fixture-run"))) as $root |
  first($spans[] | select(has("plow.evidence.id"; "fixture:fixture-run"))) as $run |
  ($run.parentSpanId == $root.spanId)
  and any($spans[]; has("plow.evidence.id"; "call-digest") and .parentSpanId == $run.spanId and
    (.startTimeUnixNano | tonumber) == (($start+46000)*1000000) and
    (.endTimeUnixNano | tonumber) == (($start+46037)*1000000))
  and all($spans[]; (has("plow.evidence.id"; "call-local") or has("plow.evidence.id"; "fixture:run-2")) | not)
' "$job/exact-narrow-tempo.json" > /dev/null

printf 'Verified published thread timing scope in full, exact-run, narrowed exact-run, and zero-count Viewer lookups.\n'

timeline_fixture_db() {
  compose exec -T postgres psql -X -qv ON_ERROR_STOP=1 -U postgres -d plow -c "$1"
}
timeline_fixture_db "UPDATE plow_load.critical_path_summary
  SET summary = summary || '{\"timeline\":[],\"timelinePartial\":false}'::jsonb,
      partial = true, cutoff_ms = cutoff_ms + 900000, window_start_ms = window_start_ms + 900000,
      published_at = clock_timestamp()"
empty_timeline=$(timeline_metadata)
api --json @"$job/timeline-query.json" "$origin/api/ds/query" > "$job/timeline-empty-frame.json"
jq -e --argjson publication "$empty_timeline" --argjson next "$((cutoff+900000))" '
  .results.A | select(.status == 200) | .frames[0] |
  ($publication[0:2] == [$next-7200000,$next]) and $publication[3:] == ["Complete",false]
  and (.data.values | transpose) == [[null,null,null,null,null,null] + $publication]
' "$job/timeline-empty-frame.json" >/dev/null

timeline_fixture_db "DELETE FROM plow_load.critical_path_summary"
api --json @"$job/timeline-query.json" "$origin/api/ds/query" > "$job/timeline-missing-frame.json"
jq -e '
  .results.A | select(.status == 200) | .frames[0] | .data.values | transpose |
  . == [[null,null,null,null,null,null,null,null,null,"Unavailable",null]]
' "$job/timeline-missing-frame.json" >/dev/null
printf 'Verified same-cutoff timeline coverage with bands, a later empty publication, and no publication.\n'
