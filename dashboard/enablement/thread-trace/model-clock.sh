api "$origin/api/dashboards/uid/plow-overview" > "$job/model-dashboard.json"
jq -e --arg from "$start" --arg to "$cutoff" '
  .dashboard | select(.description | contains("one representative interval") and contains("Agent run span attributes")) |
  {from:$from,to:$to,queries:[.panels[] | select(.id == 12) | .targets[0]]}
' "$job/model-dashboard.json" > "$job/model-ranking-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/model-ranking-query.json" \
  "$origin/api/ds/query" > "$job/model-ranking.json"
jq -e --argjson start "$start" --argjson cutoff "$cutoff" '
  .results.A.frames[0] |
  [ .schema.fields[].name ] as $fields |
  .data.values as $columns |
  reduce range(0; $fields | length) as $i ({}; .[$fields[$i]] = $columns[$i][0]) |
  select(.["Activity class"] == "model_call"
    and .["Effective from (UTC)"] == $start and .["Effective to (UTC)"] == $cutoff
    and .["Timing basis"] == "Elapsed time attributed directly to the agent run. It can include harness overhead."
    and .["Top contributor thread"] == "fixture:critical-overlap" and .["Top contributor elapsed time"] == 45250
    and .["Trace lookup from (UTC)"] == ($start + 4000) and .["Trace lookup to (UTC)"] == ($start + 23000)) |
  {from:(.["Trace lookup from (UTC)"] | tostring), to:(.["Trace lookup to (UTC)"] | tostring), queries:[{
    refId:"A", view:"threadTrace", threadId:.["Top contributor thread"],
    datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}
  }]}
' "$job/model-ranking.json" > "$job/model-lookup-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/model-lookup-query.json" \
  "$origin/api/ds/query" > "$job/model-lookup.json"
model_trace=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/model-lookup.json")
jq -n --arg id "$model_trace" '{from:"0",to:"0",queries:[{
  refId:"A",queryType:"traceId",query:$id,datasource:{type:"tempo",uid:"plow-tempo"}
}]}' > "$job/model-tempo-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/model-tempo-query.json" \
  "$origin/api/ds/query" > "$job/model-tempo.json"
jq -e --argjson start "$start" '
  .results.A.frames[0] |
  [ .schema.fields[].name ] as $fields |
  .data.values as $columns |
  [range(0; $columns[0] | length) as $row |
    reduce range(0; $fields | length) as $i ({}; .[$fields[$i]] = $columns[$i][$row]) |
    .tags |= (map({key, value}) | from_entries)] as $spans |
  [$spans[] | select(.operationName == "Agent run")] as $runs |
  ($runs | length == 1) and ($runs[0] |
    .startTime == ($start + 4000) and .duration == 20250
    and .tags["plow.source"] == "t3_history" and .tags["plow.evidence.id"] == "critical-overlap"
    and .tags["plow.activity.classification"] == "model_call"
    and .tags["plow.timing.basis"] == "Enclosing agent run elapsed time. Model call credits intervals to the run and can include harness overhead.")
  and any($spans[]; .parentSpanID == $runs[0].spanID and .duration == 1000
    and .tags["plow.evidence.id"] == "critical-overlap-command"
    and .tags["plow.activity.classification"] == "command_execution" and .tags["plow.timing.basis"] == null)
' "$job/model-tempo.json" > /dev/null
