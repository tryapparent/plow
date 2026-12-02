jq '
  {streams: [{stream: {plow_source:"codex_history", fixture_variant:"receipt-decoys"},
    values: [.streams[] | select(.stream.plow_source=="codex_history") | .values[]
      | (.[1] | fromjson) as $record | select($record.callId == "call-wait" or $record.callId == "call-named")
      | [.[0], ($record | .sessionId = "other-fixture-session" | .eventId = "other-session-" + .eventId | tojson)],
        [.[0], ($record | .callId = "other-fixture-call" | .eventId = "other-call-" + .eventId | tojson)],
        [.[0], ($record | .kind = "other_fixture_kind" | .eventId = "other-kind-" + .eventId | tojson)],
        [((($record.timestampMs + (if $record.kind == "function_call" then -1 else 2 end)) | tostring) + "000000"),
          ($record | .eventId = "outside-window-" + .eventId | tojson)]]
      | unique}]}
' "$job/evidence.json" > "$job/receipt-decoys.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/receipt-decoys.json" "http://$loki/loki/api/v1/push"
jq -n --arg from "$((start+31900))" --arg to "$((start+36100))" '{
  from:$from,to:$to,queries:[{refId:"A",view:"threadTrace",threadId:"fixture:thread-selected",
    datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}}]
}' > "$job/receipt-span-query.json"
api --json @"$job/receipt-span-query.json" "$origin/api/ds/query" > "$job/receipt-span.json"
receipt_trace=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/receipt-span.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$receipt_trace" > "$job/receipt-tempo.json"
for call in call-wait call-named; do
  jq -er --arg call "$call" '
    [.batches[].scopeSpans[].spans[]
     | select(any(.attributes[]; .key == "plow.evidence.id" and .value.stringValue == $call))]
    | select(length == 1) | .[0] as $span
    | first($span.attributes[] | select(.key == "plow.evidence.query")).value.stringValue | fromjson
    | select(.from == ($span.startTimeUnixNano | rtrimstr("000000")) and
             (.to | tonumber) == (($span.endTimeUnixNano | rtrimstr("000000") | tonumber) + 1))
    | select((.queries | length) == 1 and
             .queries[0].datasource.uid == "plow-source-evidence" and .queries[0].maxLines == 20)
  ' "$job/receipt-tempo.json" > "$job/$call-receipts-query.json"
  api --json @"$job/$call-receipts-query.json" "$origin/api/ds/query" > "$job/$call-receipts.json"
  jq -e --arg call "$call" --slurpfile query "$job/$call-receipts-query.json" '
    .results.A.error == null and
    ([.results.A.frames[] | (.schema.fields | map(.name)) as $names
      | ($names | index("Line")) as $line
      | select($line != null)
      | .data.values[$line] as $lines
      | ($lines | keys[]) as $i
      | [$lines[$i], .data.values[$names | index("Time")][$i],
         .data.values[$names | index("labels")][$i]]]
     | sort == [
       ["Request · " + $call + "-start", ($query[0].from | tonumber),
        {plow_source:"codex_history", receipt_kind:"function_call"}],
       ["Result · " + $call + "-end", (($query[0].to | tonumber) - 1),
        {plow_source:"codex_history", receipt_kind:"function_call_output"}]
     ]) and (tostring | test("UNPROJECTED_SYNTHETIC_VALUE|other-fixture|receipt-decoys") | not)
  ' "$job/$call-receipts.json" > /dev/null
done
jq --arg from "$((start+30000))" --arg to "$((start+31000))" '.from=$from | .to=$to' \
  "$job/call-named-receipts-query.json" > "$job/receipts-empty-query.json"
api --json @"$job/receipts-empty-query.json" "$origin/api/ds/query" > "$job/receipts-empty.json"
jq -e '.results.A.error == null and
       ([.results.A.frames[]? | (.schema.fields | map(.name) | index("Line")) as $line
         | select($line != null) | .data.values[$line][]] == [])' "$job/receipts-empty.json" > /dev/null
