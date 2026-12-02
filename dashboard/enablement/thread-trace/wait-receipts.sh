jq '
  {streams: [{stream: {plow_source:"codex_history", fixture_variant:"other-wait"},
    values: [.streams[] | select(.stream.plow_source=="codex_history") | .values[]
      | (.[1] | fromjson) as $record | select($record.callId == "call-wait")
      | [.[0], ($record | .sessionId = "other-wait-session" | .eventId = "other-" + .eventId | tojson)]]}]}
' "$job/evidence.json" > "$job/other-wait-evidence.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/other-wait-evidence.json" "http://$loki/loki/api/v1/push"
jq -n --arg from "$((start+31900))" --arg to "$((start+32600))" '{
  from:$from,to:$to,queries:[{refId:"A",view:"threadTrace",threadId:"fixture:thread-selected",
    datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}}]
}' > "$job/wait-span-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/wait-span-query.json" \
  "$origin/api/ds/query" > "$job/wait-span.json"
wait_trace=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/wait-span.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$wait_trace" > "$job/wait-tempo.json"
jq -er '
  [.batches[].scopeSpans[].spans[].attributes[] | select(.key == "plow.evidence.query")]
  | select(length == 1) | .[0].value.stringValue | fromjson
' "$job/wait-tempo.json" > "$job/wait-receipts-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/wait-receipts-query.json" \
  "$origin/api/ds/query" > "$job/wait-receipts.json"
jq -e '([.results.A.frames[] | (.schema.fields | map(.name) | index("Line")) as $line
         | select($line != null) | .data.values[$line][]] | sort ==
       ["Request · call-wait-start","Result · call-wait-end"])
       and (tostring | test("other-wait-session|other-call-wait|UNPROJECTED_SYNTHETIC_VALUE") | not)' \
  "$job/wait-receipts.json" > /dev/null
jq --arg from "$((start+30000))" --arg to "$((start+31000))" '.from=$from | .to=$to' \
  "$job/wait-receipts-query.json" > "$job/wait-receipts-empty-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/wait-receipts-empty-query.json" \
  "$origin/api/ds/query" > "$job/wait-receipts-empty.json"
jq -e '.results.A.error == null and
       ([.results.A.frames[]? | (.schema.fields | map(.name) | index("Line")) as $line
         | select($line != null) | .data.values[$line][]] == [])' "$job/wait-receipts-empty.json" > /dev/null
