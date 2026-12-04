[[ $(db "SELECT estimate.estimated_usd_nano IS NULL AND estimate.priced_requests = 0
           FROM plow_read.thread_run_spend estimate
          WHERE thread_key = 'fixture:thread-selected' AND run_key = 'run:fixture-run'") == t ]]

jq -n --argjson start "$start" --argjson cutoff "$((cutoff+5000))" '
  def record($event; $offset; $fields):
    ($start+$offset) as $at |
    {record:($fields+{eventId:$event, sessionId:"fixture-session", timestampMs:$at}),
     reference:{version:1, labels:{plow_source:"codex_history"},
                timestampNs:(($at|tostring)+"000000"), lineSha256:("a"*64)}};
  def usage($event; $offset; $turn; $total; $model):
    record($event; $offset; {kind:"token_count", turnId:$turn, provider:"openai", model:$model,
      lastIncludesReasoning:true, cumulative:{total_tokens:$total},
      last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,
            output_tokens:25,reasoning_output_tokens:18,total_tokens:150}});
  def action($call; $offset; $turn):
    record($call+"-start"; $offset; {kind:"function_call", callId:$call, turnId:$turn, toolName:"fixture_tool"});
  {mode:"transform-spend-v1", windowStartMs:($cutoff-86400000), cutoffMs:$cutoff, partial:false,
   evidence:[
    usage("fixture-prior";11000;"prior";150;"gpt-6.2-sol"),
    action("call-local";12000;"first"),
    usage("fixture-usage-priced";31000;"first";300;"gpt-6.2-sol"),
    usage("fixture-usage-priced";31000;"first";300;"gpt-6.2-sol"),
    action("call-named";33000;"second"),
    usage("fixture-usage-unpriced";34500;"second";450;"unsupported"),
    action("call-ambiguous-a";37000;"third"),
    usage("fixture-usage-disputed";45500;"third";600;"gpt-6.2-sol"),
    action("call-digest";46000;"outside"),
    usage("fixture-usage-excluded";75000;"outside";750;"gpt-6.2-sol")
  ]}' > "$job/run-spend-input.json"
compose exec -T plow-etl sh -ec 'exec "$PLOW_TRANSFORM_BINARY"' < "$job/run-spend-input.json" > "$job/run-spend-native.json"
jq -e '
  [.samples[] | select(.eventId == "fixture-usage-priced")] as $priced |
  ($priced | length == 1) and $priced[0].estimatedUsdNano == 310000 and
  $priced[0].sourceAction.invocationId == "call-local" and
  any(.samples[]; .eventId == "fixture-usage-unpriced" and .sourceAction.invocationId == "call-named"
                and .estimatedUsdNano == null)
' "$job/run-spend-native.json" > /dev/null

source "$trace_checks/run-spend-scale.sh"

jq --argjson start "$start" '
  def linked_poll($sample; $session; $call; $request; $usage):
    $sample | .sessionId=$session | .eventId=("usage-"+$call) | .timestampMs=($start+$usage) |
    .sourceAction.invocationId=$call | .sourceAction.reference.timestampNs=(($start+$request|tostring)+"000000");
  first(.samples[] | select(.eventId=="fixture-usage-priced")) as $priced |
  first(.samples[] | select(.eventId=="fixture-usage-disputed")) as $disputed |
  .samples += [$priced, ($priced | .sessionId="different-session"), ($disputed | .sourceAction=null),
    ($priced | .eventId="fixture-usage-wrong-clock" |
       .sourceAction.reference.timestampNs = (($start+12001 | tostring)+"000000")),
    ($priced | .eventId="fixture-usage-multiple-owners" | .timestampMs=$start+50102 |
       .sourceAction.invocationId = "call-global" |
       .sourceAction.reference.timestampNs = (($start+50000 | tostring)+"000000")),
    linked_poll($priced;"render-process";"render-first-poll";12000;15001),
    linked_poll($priced;"process-observer";"observer-wait-a";13000;16001),
    linked_poll($priced;"compound-command";"call-compound";3000;3213)] |
  .samples += [range(1;121) as $thread | range(1;181) as $n |
    ($start+((($n-1)/20 | floor)+1)*3000+($n%20)*10+10) as $clock |
    ($priced | .sessionId="scale-session-\($thread)" | .eventId="scale-usage-\($n)" |
      .timestampMs=$clock+2 | .reference.timestampNs=(($clock+2 | tostring)+"000000") |
      .estimatedUsdNano=(if $thread == 2 and ($n == 20 or $n == 1) then 9000000
                         elif $thread == 2 and ($n >= 52 and $n <= 62 and $n != 60) then 600000
                         else $priced.estimatedUsdNano end) |
      .sourceAction.invocationId="scale-call-\($n)" |
      .sourceAction.reference.timestampNs=(($clock | tostring)+"000000"))] |
  first(.samples[] | select(.sessionId=="scale-session-2" and .eventId=="scale-usage-62")) as $last |
  .samples += [($last | .eventId="scale-usage-62-second" | .estimatedUsdNano=200000)]
' "$job/run-spend-native.json" > "$job/run-spend-publication.json"
for state in published replay; do
  compose exec -T plow-etl sh -ec '
    export PGPASSWORD=$(cat "$PLOW_ETL_WRITER_PASSWORD_FILE")
    exec node load/postgres/publish.ts publish-spend
  ' < "$job/run-spend-publication.json" > "$job/run-spend-$state.json"
done
diff -u "$job/run-spend-published.json" "$job/run-spend-replay.json"
[[ $(db "SELECT operation, count(*), sum(estimated_usd_nano) FROM plow_read.span_operation_spend
        WHERE thread_key = 'fixture:thread-selected' AND run_key = 'run:fixture-run'
          AND event_id = 'fixture-usage-priced' GROUP BY operation") == 'Rust test|1|310000' ]]
[[ $(db "SELECT run_key, operation, count(*), sum(estimated_usd_nano)
         FROM plow_read.span_operation_spend
         WHERE event_id IN ('usage-render-first-poll','usage-observer-wait-a')
         GROUP BY run_key, operation ORDER BY run_key") == \
  $'run:process-observer|Poll · post-merge verification|1|310000\nrun:render-process|Poll · render.sh|1|310000' ]]

# Refresh the comparison from both persisted sources using the same stage as the scheduled workers.
compose exec -T plow-etl sh -ec '
  exec node --input-type=module -e "import { publishOperationSpend } from \"./platform/runtime/stages.ts\"; console.log(JSON.stringify(await publishOperationSpend()))"
' > "$job/operation-spend-published.json"
jq -e '.published' "$job/operation-spend-published.json" > /dev/null
jq --arg from "$start" --arg to "$cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==44) | .targets[0]]}
' "$job/time-tokens-dashboard.json" > "$job/operation-regression-query.json"
api --json @"$job/operation-regression-query.json" "$origin/api/ds/query" > "$job/operation-regression-result.json"
jq -e '
  .results.A | select(.status == 200) | .frames[0].data.values | transpose |
  map(.[0:6]) == [["Fixture code search", 0.00062, 0.00031, 1, 10, 50]]
' "$job/operation-regression-result.json" > /dev/null
compose exec -T plow-etl sh -ec '
  exec node --input-type=module -e "import { publishOperationSpend } from \"./platform/runtime/stages.ts\"; console.log(JSON.stringify(await publishOperationSpend()))"
' > "$job/operation-spend-replayed.json"
jq -e '.published == false' "$job/operation-spend-replayed.json" > /dev/null

for selection in run:fixture-run run:empty run:missing '' ; do
  case $selection in
    run:fixture-run) state=selected ;;
    run:empty) state=empty ;;
    run:missing) state=missing ;;
    '') state=thread ;;
  esac
  scope=
  if [[ -n $selection ]]; then scope="fixture:thread-selected|$selection"; fi
  jq -e --arg from "$start" --arg to "$cutoff" --arg run "'$scope'" '
    {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==4 or .id==5) | .id as $panel |
       .targets[0] | .refId = ("A"+($panel|tostring)) |
       .rawSql |= (gsub("\\$\\{thread:sqlstring\\}"; "\u0027fixture:thread-selected\u0027") |
                   gsub("\\$\\{run:sqlstring\\}"; $run))]}
  ' "$job/dashboard.json" > "$job/run-spend-$state-query.json"
  elapsed=$(api --max-time 5 --write-out '%{time_total}' --output "$job/run-spend-$state-result.json" \
    --json @"$job/run-spend-$state-query.json" "$origin/api/ds/query")
  printf 'Saved Viewer spend queries (%s) completed in %s seconds.\n' "$state" "$elapsed"
  jq -e '.results.A4.status == 200 and .results.A5.status == 200' "$job/run-spend-$state-result.json" > /dev/null
done
jq -e --arg jsonSelected 'fixture-usage-priced,fixture-usage-unpriced,fixture-usage-disputed,fixture-usage-multiple-owners' '
  .results.A4.frames[0].data.values as $spend |
  $spend[1] as $summary |
  .results.A5.frames[0].data.values as $receipts |
  $summary[0] == "Partial · ambiguous ownership" and $summary[1] == "$0.000310000"
  and $summary[2] == "1 priced · 1 unpriced · 2 ambiguous" and $summary[4] != $summary[5]
  and $spend[0][8] == "Shared window (UTC)" and ($summary[8] | endswith($summary[5]))
  and ($receipts[1] | join(",")) == $jsonSelected and $receipts[2] == ["$0.000310000","Unknown","Unknown","Unknown"]
  and $receipts[3] == ["Estimated","Unpriced","Ambiguous","Ambiguous"] and ($receipts[6][0] | fromjson).invocationId == "call-local"
  and ($receipts[5][2:] | all(. == null)) and ($receipts[6][2:] | all(. == null))
' "$job/run-spend-selected-result.json" > /dev/null
jq -es '
  map(.results | [.A4.frames[0].data.values[1][0], .A4.frames[0].data.values[1][1], (.A5.frames[0].data.values[0] | length)]) ==
  [["Unknown · no exact request receipts","Unknown",0],["Run unavailable in the trace publication",null,0],
   ["Open an exact run to see its spend.",null,0]]
' "$job/run-spend-empty-result.json" "$job/run-spend-missing-result.json" "$job/run-spend-thread-result.json" > /dev/null
jq --arg from "$start" --arg to "$cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==31) | .targets[0]]}
  | select(.queries | length == 1)
' "$job/time-tokens-dashboard.json" > "$job/operation-spend-scale-query.json"
api --max-time 5 --json @"$job/operation-spend-scale-query.json" "$origin/api/ds/query" > "$job/operation-spend-scale.json"
jq -e '.results.A | .status == 200 and
    (any(.frames[].data.values[0][]; . == "Unmatched to a span") and
     any(.frames[].data.values | transpose[]; .[0] == "Poll · post-merge verification" and .[1] == 0.00031))' \
  "$job/operation-spend-scale.json" > /dev/null
api "$origin/api/dashboards/uid/plow-operation-spans" > "$job/operation-spans-dashboard.json"
jq --arg from "$start" --arg to "$cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==1) | .targets[0] |
    .rawSql |= (split("${__from}") | join($from) | split("${__to}") | join($to) |
      split("${thread:sqlstring}") | join("\u0027\u0027") |
      split("${run:sqlstring}") | join("\u0027\u0027") |
      split("${operation:sqlstring}") | join("\u0027Rust test\u0027"))]}
  | select(.queries | length == 1)
' "$job/operation-spans-dashboard.json" > "$job/operation-spans-scale-query.json"
api --max-time 5 --json @"$job/operation-spans-scale-query.json" "$origin/api/ds/query" > "$job/operation-spans-scale.json"
jq -e '.results.A | select(.status == 200) | .frames[0] |
  ([.schema.fields[].name] | index("Estimated API cost")) as $cost |
  ([.schema.fields[].name] | index("Tool or wait target")) as $context |
  any(.data.values | transpose[]; .[$cost] == 0.00031 and .[$context] == "cargo test")' \
  "$job/operation-spans-scale.json" > /dev/null
jq '.queries[0].rawSql |= gsub("Rust test"; "Compound shell invocation")' \
  "$job/operation-spans-scale-query.json" > "$job/command-stages-query.json"
api --json @"$job/command-stages-query.json" "$origin/api/ds/query" > "$job/command-stages-result.json"
jq -e '
  .results.A.frames[0].data.values | transpose |
  map(select(.[7] == "fixture:compound-command") | .[2:6]) as $rows |
  if $rows == [["1. git switch -c fixture\n2. sed -n \u00272,4p\u0027 notes.md\n3. cat notes.md → head -15", 212, 212, 0.00031]]
  then true else error("Expected one priced compound span, got " + ($rows|tojson)) end
' "$job/command-stages-result.json" > /dev/null
jq '.queries[0].rawSql |= gsub("Rust test"; "exec")' "$job/operation-spans-scale-query.json" > "$job/short-span-query.json"
api --json @"$job/short-span-query.json" "$origin/api/ds/query" > "$job/short-span-response.json"
jq -e --argjson start "$((start+3000))" '
  .results.A.frames[0] |
  ([.schema.fields[].name]) as $names |
  first(.data.values | transpose[] |
    . as $row | [$names, $row] | transpose | map({key:.[0],value:.[1]}) | from_entries |
    select(._thread == "scale:thread-1" and .["Full duration"] == 1 and .["Estimated API cost"] == 0.00031 and ._from == $start and ._to == ($start+1000)))
' "$job/short-span-response.json" > "$job/short-span-selection.json"
jq -c '{from:(._from|tostring),to:(._to|tostring),queries:[{
  refId:"A",view:"threadTrace",threadId:._thread,
  datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}
}]}' "$job/short-span-selection.json" > "$job/short-span-lookup.json"
trace=$(api --json @"$job/short-span-lookup.json" "$origin/api/ds/query" | jq -er '.results.A.frames[0].data.values[0][0]')
jq --arg trace "$trace" '.queries = [{refId:"A",queryType:"traceId",query:$trace,
  datasource:{type:"tempo",uid:"plow-tempo"}}]' "$job/short-span-lookup.json" > "$job/short-span-tempo-query.json"
api --json @"$job/short-span-tempo-query.json" "$origin/api/ds/query" |
  jq -e --slurpfile selection "$job/short-span-selection.json" '
    .results.A.frames[0] | ([.schema.fields[].name] | index("spanID")) as $i |
    [.data.values[$i][] | select(. == $selection[0]._span)] | length == 1
  ' > /dev/null
printf 'Verified exact-run estimates, scoped deduplication, ambiguous and unpriced receipts, and both publication cutoffs as a Viewer.\n'
