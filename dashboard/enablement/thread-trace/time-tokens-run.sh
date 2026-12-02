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
