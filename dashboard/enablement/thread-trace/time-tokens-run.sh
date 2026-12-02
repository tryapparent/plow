jq -n --arg from "$start" --arg to "$((start+110000))" '{
  from:$from,to:$to,queries:[{refId:"A",format:"table",rawQuery:true,
    rawSql:"SELECT r.thread_key, r.run_key, count(*)::integer FROM plow_read.timeline_runs r JOIN plow_read.timeline_blocks b USING (cutoff_ms, thread_key, run_key) WHERE r.thread_key = $$fixture:thread-selected$$ AND r.run_key = $$run:fixture-run$$ GROUP BY r.thread_key,r.run_key",
    datasource:{type:"grafana-postgresql-datasource",uid:"plow-runtime-postgres"}}]
}' > "$job/timeline-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/timeline-query.json" "$origin/api/ds/query" > "$job/timeline-frame.json"
timeline_thread=$(jq -er '.results.A.frames[0].data.values[0][0]' "$job/timeline-frame.json")
timeline_run=$(jq -er '.results.A.frames[0].data.values[1][0]' "$job/timeline-frame.json")
jq -e '.results.A.frames[0].data.values[2][0] > 0' "$job/timeline-frame.json" >/dev/null
jq --arg thread "$timeline_thread" --arg run "$timeline_run" \
  '.queries[0] |= (.threadId=$thread | .runKey=$run)' "$job/lookup.json" > "$job/exact-run.json"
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
    select([.schema.fields[].name] == ["Trace ID", "Coverage"]) | .data.values[1][0]) |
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
