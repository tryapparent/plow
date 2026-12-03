spend_cutoff=$(( $(date +%s%3N) + 60000 ))
spend_base=$(( (spend_cutoff / 300000 - 1) * 300000 + 1000 ))
jq -nc --argjson base "$spend_base" --argjson cutoff "$spend_cutoff" '
  def entry: [(.timestampMs|tostring)+"000000",tojson];
  def usage($id; $session; $at; $total; $model):
    {kind:"token_count",eventId:$id,sessionId:$session,timestampMs:$at,provider:"openai",model:$model,
     lastIncludesReasoning:true,last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,
       output_tokens:25,reasoning_output_tokens:18,total_tokens:150},cumulative:{total_tokens:$total}};
  {streams:[{stream:{plow_source:"codex_history",fixture:"spend"},values:[
    usage("spend-expired";"spend-old";$cutoff-86399998;150;"gpt-6.2-sol"),
    usage("spend-first";"spend-session";$cutoff-3600001;150;"gpt-6.2-sol"),
    {kind:"function_call",eventId:"spend-edit",sessionId:"spend-session",timestampMs:($base+5),toolName:"functions.apply_patch",callId:"spend-edit-call",turnId:"spend-turn"},
    (usage("spend-implement";"spend-session";$base+10;300;"gpt-6.2-sol") + {turnId:"spend-turn"}),
    usage("spend-repeat";"spend-session";$base+20;300;"gpt-6.2-sol"),
    usage("spend-unpriced";"spend-session";$base+30;450;"fixture-unknown"),
    {kind:"function_call",eventId:"retry-lookup",sessionId:"retry-session",timestampMs:($base+207),
     toolName:"exec_command",toolInput:"gh run view 10 -R github.com/example/app",callId:"retry-lookup-call",turnId:"retry-turn"},
    (usage("retry-priced";"retry-session";$base+211;150;"gpt-6.2-sol") + {turnId:"retry-turn"})
  ]|map(entry)}]}' > "$job/spend-evidence.json"
loki_http loki/api/v1/push --json @"$job/spend-evidence.json"
jq -nc --argjson base "$spend_base" '
  def attempt($n; $try; $outcome):
    ($base+$n*20+$try*5) as $at |
    {kind:"github_actions_attempt",eventId:("retry-fixture:"+($n|tostring)+":"+($try|tostring)),timestampMs:$at,
     repository:"example/app",workflowId:"11",headSha:("a"*40),runId:($n|tostring),attempt:($try|tostring),
     status:"completed",conclusion:$outcome,lastJobCompletedMs:$at,jobsComplete:true};
  def job($run; $attempt; $job; $name; $outcome):
    {kind:"github_actions_job",repository:"example/app",runId:($run|tostring),attempt:($attempt|tostring),
     headSha:("a"*40),jobId:$job,jobName:$name,status:"completed",conclusion:$outcome,
     eventId:("job:"+($attempt|tostring)+":"+$job+":"+$outcome),
     startedMs:($base+10),completedMs:($base+40),observedMs:($base+45)};
  def step($job; $number; $label):
    job(10;1;$job;"";"failure") | del(.jobName,.startedMs,.completedMs) |
    . + {kind:"github_actions_step",stepNumber:$number,stepName:$label,eventId:("step:"+$job+":"+($number|tostring))};
  {streams:[{stream:{plow_source:"github_history",fixture:"ci-retry"},values:[
    [($base+205|tostring)+"000000", (attempt(10;1;"failure") + {jobCount:2}|tojson)],
    [($base+210|tostring)+"000000", (attempt(10;2;"success")|tojson)],
    [($base+405|tostring)+"000000", (attempt(20;1;"failure") + {jobCount:1}|tojson)],
    [($base+410|tostring)+"000000", (attempt(20;2;"success")|tojson)],
    [($base+40|tostring)+"000001", (job(10;1;"77";"Other jobs";"failure") + {eventId:"job:77:legacy-name"}|tojson)],
    [($base+41|tostring)+"000002", (job(10;1;"77";"Platform / verify (linux)";"failure")|tojson)],
    [($base+42|tostring)+"000003", (job(10;2;"77";"Platform / verify (linux)";"success")|tojson)],
    [($base+43|tostring)+"000004", (job(10;1;"78";"Platform / verify (linux)";"failure")|tojson)],
    [($base+44|tostring)+"000005", (job(10;1;"78";"Platform / verify (linux)";"success")|tojson)],
    [($base+45|tostring)+"000006", (step("78";2;"Ambiguous parent")|tojson)],
    [($base+46|tostring)+"000007", (step("77";4;"Build and verify")|tojson)],
    [($base+47|tostring)+"000008", (step("77";5;"Different head") + {headSha:("b"*40)}|tojson)],
    [($base+48|tostring)+"000009", (step("77";6;"Different host") + {host:"elsewhere.example"}|tojson)],
    [($base+49|tostring)+"000010", (step("77";7;"Active revision") + {status:"in_progress"}|tojson)]
  ]}]}' > "$job/ci-retry-evidence.json"
loki_http loki/api/v1/push --json @"$job/ci-retry-evidence.json"
spend_request=$(jq -nc --argjson cutoff "$spend_cutoff" '{cutoffMs:$cutoff}')
invoke PlowSpend/roll "$spend_request" spend-first > "$job/spend-first.json"
invoke PlowSpend/roll "$spend_request" spend-replay > "$job/spend-replay.json"
diff -u "$job/spend-first.json" "$job/spend-replay.json"
[[ $(postgres "SELECT totals->>'estimatedUsdNano' FROM plow_read.spend_latest") == 1240000 ]]
[[ $(postgres "SELECT activity_reference->>'lineSha256' IS NOT NULL FROM plow_read.spend_receipts WHERE event_id='spend-implement'") == t ]]
[[ $(postgres "SELECT source_action->>'invocationId' = 'spend-edit-call' AND source_action->'reference' = activity_reference FROM plow_read.spend_receipts WHERE event_id='spend-implement'") == t ]]
[[ $(postgres "SELECT source_action IS NULL FROM plow_read.spend_receipts WHERE event_id='spend-repeat'") == t ]]
[[ $(postgres "SELECT recovered_runs = 2 AND example_run_id = '20' AND failed_attempt = 1 AND recurring_workflows = 1 FROM plow_read.spend_ci_retries") == t ]]
postgres "SELECT summary->'ciInvestigation' FROM plow_load.spend" | jq -e '
  .coverage == {observedReceipts:5,pricedReceipts:4,ambiguousReceiptIds:0,
    exclusions:{no_exact_action:3,unknown_literal_target:1}}
  and .matchedRequests == 1 and .pricedRequests == 1 and .matchedRuns == 1 and .estimatedUsdNano == 310000
  and .workflows == [{repository:"example/app",workflowId:"11",matchedRequests:1,pricedRequests:1,matchedRuns:1,estimatedUsdNano:310000}]'
recovery_sql="SELECT run_id, attempt, outcome, source_receipt FROM plow_read.spend_ci_recovery_receipts
  WHERE repository = 'example/app' AND workflow_id = '11' AND cutoff_ms = $spend_cutoff ORDER BY run_id, attempt"
jq -nc --arg sql "$recovery_sql" '{
  from:"now-7d",to:"now",queries:[{refId:"A",datasource:{uid:"plow-runtime-postgres",type:"grafana-postgresql-datasource"},
    format:"table",rawQuery:true,rawSql:$sql}]
}' > "$job/ci-recovery-receipts-query.json"
grafana_api ds/query --json @"$job/ci-recovery-receipts-query.json" > "$job/ci-recovery-receipts-grafana.json"
jq -e '.results.A.frames[0].data.values == [
  ["10","10","20","20"],[1,2,1,2],["failure","success","failure","success"],
  ["retry-fixture:10:1","retry-fixture:10:2","retry-fixture:20:1","retry-fixture:20:2"]]' "$job/ci-recovery-receipts-grafana.json"
viewer_account=$(grafana_api serviceaccounts --data '{"name":"ci-recovery-proof","role":"Viewer"}' -H 'Content-Type: application/json' | jq -er .id)
viewer_token=$(grafana_api "serviceaccounts/$viewer_account/tokens" --data '{"name":"receipt-proof"}' -H 'Content-Type: application/json' | jq -er .key)
viewer_api() {
  local endpoint=$1
  shift
  curl -fsS --max-time 15 -H "Authorization: Bearer $viewer_token" "http://$grafana/api/$endpoint" "$@"
}
viewer_api dashboards/uid/plow-ci-recovery-evidence > "$job/ci-child-dashboard.json"
jq --arg cutoff "'$spend_cutoff'" --arg repository "'example/app'" --arg workflow "'11'" '{from:"now-24h",to:"now",queries:[
  .dashboard.panels[]|select(.id==4)|.targets[0] |
  .rawSql |= (split("${repository:sqlstring}") | join($repository)) |
  .rawSql |= (split("${workflow:sqlstring}") | join($workflow)) |
  .rawSql |= (split("${cutoff:sqlstring}") | join($cutoff))
]}' "$job/ci-child-dashboard.json" > "$job/ci-child-query.json"
viewer_api ds/query --json @"$job/ci-child-query.json" > "$job/ci-child-grafana.json"
jq -e --arg stamp "$((spend_base+46))000007" --arg observed "$((spend_base+45))" '
  .results.A.frames[0].data.values as $v |
  $v[0] == ["10 / 1","10 / 1","20 / 1"]
  and $v[1] == ["Platform / verify (linux) · #77","Step 4 · Build and verify · job #77",""]
  and $v[2] == ["Failure · partial (conflicting revisions)","Failure · partial (conflicting revisions)","Missing child receipts"]
  and $v[3][1] == "Unknown · see receipt clock"
  and $v[4][2] == null
  and ($v[5][1] | fromjson |
    .completed_ms == null and .started_ms == null and .observed_ms == ($observed|tonumber)
    and .job_id == "77" and .step_number == 4 and .event_id == "step:77:4"
    and .reference.labels.plow_source == "github_history" and .reference.labels.fixture == "ci-retry"
    and (.reference.labels | has("ci_kind") or has("ci_run") or has("ci_status") | not)
    and .reference.timestampNs == $stamp
    and (.reference.lineSha256 | test("^[a-f0-9]{64}$")))
' "$job/ci-child-grafana.json"
jq --arg from "$((spend_base+45))" --arg to "$((spend_base+47))" '
  (.results.A.frames[0].data.values[5][1] | fromjson) as $receipt |
  ($receipt.reference.labels | to_entries | map(.key+"="+(.value|tojson)) | join(",")) as $stream |
  {from:$from,to:$to,queries:[{refId:"A",datasource:{uid:"plow-source-evidence",type:"loki"},
    expr:("{"+$stream+"} | label_format plow_clock=`{{ unixEpochNanos __timestamp__ }}` | plow_clock="
      + ($receipt.reference.timestampNs|tojson) + " | json plow_receipt_event=\"eventId\" | plow_receipt_event=" + ($receipt.event_id|tojson))}]}
' "$job/ci-child-grafana.json" > "$job/ci-child-replay-query.json"
viewer_api ds/query --json @"$job/ci-child-replay-query.json" > "$job/ci-child-replay.json"
replayed_digest=$(jq -jer '.results.A.frames[0] | .data.values[.schema.fields | map(.name) | index("Line")][0]' \
  "$job/ci-child-replay.json" | sha256sum | cut -d' ' -f1)
[[ $replayed_digest == "$(jq -er '.results.A.frames[0].data.values[5][1]|fromjson|.reference.lineSha256' "$job/ci-child-grafana.json")" ]]

grafana_api dashboards/uid/plow-time-tokens > "$job/spend-dashboard.json"
jq '{from:"now-24h",to:"now",queries:[.dashboard.panels[]|select(.id==45)|.targets[0]]}' \
  "$job/spend-dashboard.json" > "$job/ci-retry-query.json"
grafana_api ds/query --json @"$job/ci-retry-query.json" > "$job/ci-retry-grafana.json"
jq -e --arg path "d/plow-ci-recovery-evidence/ci-recovery-evidence?var-repository=example/app&var-workflow=11&var-cutoff=$spend_cutoff" '
  .results.A.frames[0] | .data.values as $v | $v[0] == ["app · #11","1 of 3 candidates"] and $v[1] == [2,null]
  and $v[2] == ["$0.00031 (partial)",null]
  and $v[4] == ["https://github.com/example/app/actions/runs/20/attempts/1",null]
  and any(.schema.fields | to_entries[]; .value.name == "Associated estimated USD nano" and $v[.key] == [310000,null])
  and any(.schema.fields | to_entries[]; .value.name == "Evidence path" and $v[.key] == [$path,null])' "$job/ci-retry-grafana.json"

jq -nc --argjson at "$((spend_base + 35))" '
  {kind:"token_count",eventId:"spend-late",sessionId:"spend-session",timestampMs:$at,provider:"openai",model:"gpt-6.2-astra",
   lastIncludesReasoning:true,last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,
      output_tokens:25,reasoning_output_tokens:18,total_tokens:150},cumulative:{total_tokens:600}} as $receipt |
  {streams:[{stream:{plow_source:"codex_history",fixture:"spend"},values:[[($at|tostring)+"000000",($receipt|tojson)]]}]}' +    > "$job/spend-late-evidence.json"
loki_http loki/api/v1/push --json @"$job/spend-late-evidence.json"
spend_next=$((spend_cutoff + 4))
invoke PlowSpend/roll "$(jq -nc --argjson cutoff "$spend_next" '{cutoffMs:$cutoff}')" spend-refresh > "$job/spend-refresh.json"
[[ $(postgres "SELECT count(*) FROM plow_read.spend_receipts WHERE event_id='spend-expired'") == 0 ]]
[[ $(postgres "SELECT estimated_usd_nano FROM plow_read.spend_receipts WHERE event_id='spend-late'") == 1240000 ]]
[[ $(postgres "SELECT status FROM plow_read.spend_receipts WHERE event_id='spend-unpriced'") == unknown_price ]]

[[ $(postgres "SELECT cutoff_ms - window_start_ms FROM plow_read.spend_latest") == 86400000 ]]
[[ $(postgres "SELECT count(*) FROM plow_read.spend_by_hour") == 25 ]]
spend_query="SELECT (s.totals->>'estimatedUsdNano')::bigint AS estimated, (s.totals->>'implementationUsdNano')::bigint AS implementation,
    s.totals = d.cumulative AS trend_matches
  FROM plow_read.spend_latest s JOIN plow_read.spend_by_hour d USING (cutoff_ms)
  WHERE d.point_ms = s.cutoff_ms"
jq -nc --arg sql "$spend_query" '{
  from:"now-24h",to:"now",queries:[{refId:"A",datasource:{uid:"plow-runtime-postgres",type:"grafana-postgresql-datasource"},
    format:"table",rawQuery:true,rawSql:$sql}]
}' > "$job/spend-query.json"
grafana_api ds/query --json @"$job/spend-query.json" > "$job/spend-grafana.json"
jq -e '.results.A.frames[0].data.values == [[2170000],[1550000],[true]]' "$job/spend-grafana.json"
