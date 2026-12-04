jq -nc --argjson start "$start" '
  def timed($offset; $fields):
    ($start+$offset) as $at | [($at|tostring)+"000000",($fields+{timestampMs:$at}|tojson)];
  def attempt($id; $attempt; $outcome; $at):
    timed($at; {kind:"github_actions_attempt",eventId:("tt-ci-"+$id+"-"+$attempt),
      repository:"fixture/plow",workflowId:"11",headSha:("a"*40),runId:$id,attempt:$attempt,
      status:"completed",conclusion:$outcome,jobsComplete:true,lastJobCompletedMs:($start+$at)});
  def usage($id; $session; $total):
    {kind:"token_count",eventId:$id,sessionId:$session,model:"gpt-6.2-sol",provider:"openai",
     lastIncludesReasoning:true,cumulative:{total_tokens:$total},
     last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,
           output_tokens:25,reasoning_output_tokens:18,total_tokens:150}};
  {streams:[{stream:{plow_source:"codex_history", fixture:"time-tokens"}, values:[
    timed(4000; usage("tt-first";"time-tokens-unattributed";150)),
    timed(4500; {kind:"function_call",eventId:"tt-edit",sessionId:"time-tokens-implement",toolName:"functions.apply_patch"}),
    timed(5000; usage("tt-second";"time-tokens-implement";150)),
    timed(5250; {kind:"function_call",eventId:"tt-inspect",sessionId:"time-tokens-investigate",toolName:"exec_command",toolInput:"git status"}),
    timed(5500; usage("tt-third";"time-tokens-investigate";150)),
    timed(5750; usage("tt-unknown";"time-tokens-unattributed";300)+{model:"unsupported",provider:null})
  ]},{stream:{plow_source:"github_history",fixture:"time-tokens"},values:[
    timed(6000; {kind:"github_pr",eventId:"tt-merge",repository:"fixture/plow",prNumber:"15",status:"merged",
      openedMs:($start-114000),mergedMs:($start+6000)}),
    attempt("10";"1";"failure";7000), attempt("10";"2";"success";8000),
    attempt("20";"1";"failure";9000), attempt("20";"2";"success";10000)
  ]}]}' > "$job/time-tokens-evidence.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' --json @"$job/time-tokens-evidence.json" "http://$loki/loki/api/v1/push"
for publication in PlowSpend/roll PlowCycleTime/cycleTime; do
  curl -fsS --max-time 90 --json @"$job/roll.json" "http://$restate/$publication" > "$job/${publication%%/*}.json"
done

api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/time-tokens-dashboard.json"
jq -e '.meta.provisioned and all(.dashboard.panels[].targets[]?; .scenarioId == null)' "$job/time-tokens-dashboard.json" >/dev/null
jq -e '.dashboard |
    .time == {from:"now-24h",to:"now"}
    and (.description | contains("24-hour time target (panel 11)") and contains("anomaly target (panel 16)"))
    and all(.panels[]; .type != "table")
    and any(.panels[]; .id == 11 and .type == "stat" and any(.targets[]; .datasource.uid == "plow-runtime-postgres"))
    and any(.panels[]; .id == 50 and .type == "gauge"
      and any(.transformations[]; .id == "rowsToFields"))
    and any(.panels[]; .id == 13 and any(.transformations[];
      .id == "partitionByValues" and .options.fields == ["Thread key","Thread"]))
  ' "$job/time-tokens-dashboard.json" > /dev/null
api "$origin/api/dashboards/uid/plow-ci-verifier" > "$job/ci-dashboard.json"
jq -ce --slurpfile ci "$job/ci-dashboard.json" \
  --arg from "$((cutoff-86400000))" --arg to "$cutoff" --arg repo "'fixture/plow'" --arg preceding "'50'" '
  ($ci[0] | select(.meta.provisioned) | .dashboard.panels[] | select(.id == 45) | .targets[0]) as $recovery |
  {from:$from,to:$to,queries:([.dashboard.panels[] | .id as $panel | .targets[]?
    | select(.datasource.uid=="plow-runtime-postgres") | .refId=("A"+($panel|tostring))
    | .rawSql |= (split("${repository:sqlstring}") | join($repo)
      | split("${preceding:sqlstring}") | join($preceding))] + [$recovery | .refId = "A45"])}
' "$job/time-tokens-dashboard.json" > "$job/time-tokens-queries.json"
api --json @"$job/time-tokens-queries.json" "$origin/api/ds/query" > "$job/time-tokens-frames.json"
published_flags=$(db "SELECT json_build_array(partial,ci_partial) FROM plow_read.critical_path_summary")
time_anomaly_counts=$(db "SELECT json_build_array(recent_groups,eligible_groups)
  FROM plow_read.activity_anomaly_coverage WHERE kind = 'time'")
[[ $(db "SELECT EXISTS (SELECT FROM plow_read.thread_critical_path WHERE classification = 'scheduled_wait')
  AND NOT EXISTS (SELECT FROM plow_read.critical_path_by_activity WHERE classification IN ('scheduled_wait','human_wait'))
  AND (SELECT sum(duration_ms) FROM plow_read.critical_path_by_activity) =
      (SELECT sum(end_ms-start_ms) FROM plow_read.thread_critical_path
       WHERE classification NOT IN ('scheduled_wait','human_wait'))") == t ]]
spend_coverage=$(db "SELECT json_build_array(window_start_ms,partial,unresolved_receipts,
  (totals->>'pricedRequests')::bigint,pricing_revision,attribution_revision) FROM plow_read.spend_latest")
jq -e --argjson cutoff "$cutoff" --argjson published "$published_flags" --argjson spend "$spend_coverage" \
  --argjson timeAnomalyCounts "$time_anomaly_counts" '
  .results as $r |
  def rows($query): $r[$query].frames[0].data.values | transpose;
  def records($query):
    [$r[$query].frames[0].schema.fields[].name] as $names |
    rows($query) | map(. as $row | [range($names|length) | {key:$names[.],value:$row[.]}] | from_entries);
  def matchShare($query; $label): rows($query) as $rows |
    ($rows | map(select(.[0] != null)) | last | .[3]) as $latest |
    $latest != null and $latest == ($rows | map(select(.[1] == $label)) | first | .[3]);
  (rows("A17") | map(.[0:2])) as $cards |
  (rows("A13") | map(.[2:4])) as $blocks |
  if all($r[]; .status == 200 and .error == null) then {
    measuredTimeShare: matchShare("A11"; "Model call"),
    publishedTimeCoverage: all(rows("A11")[];
      .[5] == $cutoff-86400000 and .[6] == $cutoff and (.[7] | type) == "number"
      and .[8] == (if $published[0] or $published[1] then "Partial" else "Complete" end)
      and .[9:11] == $published),
    timeAnomalyCoverage: (records("A16") | length == 1 and all(.[];
      .Activity == "Incomplete collection" and .["Coverage status"] == "incomplete_collection"
      and .["Prior window start (UTC)"] == $cutoff-86400000
      and .["Recent window start (UTC)"] == $cutoff-3600000
      and .["Source cutoff (UTC)"] == $cutoff
      and .["Published (UTC)"] == rows("A11")[0][7]
      and [.["Recent groups"], .["Eligible groups"]] == $timeAnomalyCounts
      and .["Eligible groups"] == 0
      and [.["Source partial"], .["CI source partial"]] == $published
      and .["Added time"] == null and .["Latest hour"] == null and .["Prior hourly avg"] == null
      and .["Anomaly revision"] == "latest-hour-prior-hourly-total-5-samples-50-percent-v1-codex-command-elapsed"
      and .["Evidence digest"] == null and .["Evidence query"] == null and has("Receipt") and .Receipt == null)),
    implementationShare: (matchShare("A32"; "Implement") and any(rows("A32")[]; .[1] == "Implement" and .[3] == (1/3))),
    implementationCoverage: ((rows("A32") | map(select(.[0] != null)) | last | .[5:7]) == [1,0.00031]),
    attributedCostShare: (rows("A32") as $cost |
      (([$cost[] | select(.[0] != null)] | last | .[15]) - (2/3) | fabs) < 0.000001
      and all($cost[]; if .[0] == $cutoff then .[15] != null else .[15] == null end)),
    spendPublicationCoverage: all(rows("A32")[];
      .[7] == $spend[0] and .[8] == $cutoff and (.[9] | type) == "number"
      and .[10] == (if $spend[1] then "Partial" else "Complete" end)
      and .[11:15] == $spend[2:6]),
    spendAnomalyStatus: any(rows("A44")[]; .[0] == "Incomplete collection" and .[1] == null and .[8] == "3 unresolved receipts"),
    threadTimeline: (any($blocks[]; . == ["fixture:thread-selected", "run:fixture-run"])
      and ([$blocks[] | select(.[0] == "fixture:critical-overlap") | .[1]] | unique
        | index("run:scheduled-run") != null and index("run:handoff-run") != null)),
    runningThread: ((rows("A13") | map(select(.[3] == "run:observed-running") | .[:6])) ==
      [[$cutoff-15000,$cutoff-7000,"fixture:observed-running","run:observed-running","Review a running thread","running"]]),
    cardRun: (any($cards[]; .[0] == "fixture:thread-selected") and all($cards[]; . as $card | any($blocks[]; . == $card))),
    prDurationSamples: any(rows("A15")[]; .[1:] == [120000,120000,120000,1]),
    mergedPrCount: any(rows("A19")[]; .[1] == 1),
    operationTime: ((records("A12") | length > 0) and
      all(records("A12")[]; .["Source cutoff (UTC)"] == $cutoff) and
      any(records("A12")[]; .Operation == "Rust test" and .Spans >= 2) and
      any(records("A12")[]; .Operation == "Guarded push" and .["Credited time"] == 3000) and
      any(records("A12")[]; .Operation == "GitHub Actions wait" and .["Credited time"] == 10000) and
      any(records("A12")[]; .Operation == "Parallel process poll" and .["Credited time"] == 1000)),
    operationSpend: (records("A31") | length == 1 and
      .[0].Operation == "Unmatched to a span" and .[0]["Priced requests"] == 3 and
      .[0]["Source cutoff (UTC)"] == $cutoff and .[0]["Estimated API cost"] == 0.00093),
    hourlyTime: ([rows("A11")[] | .[0] | select(. != null)] | length == 25 and last == $cutoff),
    hourlySpend: ([rows("A32")[] | .[0] | select(. != null)] | length == 25 and last == $cutoff),
    hourlyPrs: (rows("A19") | length == 24 and all(.[]; .[0] % 3600000 == 0)),
    plantGauges: (records("A50") |
      map([.Gauge,.Value,.Status,.["Cutoff ms"]]) ==
        [["Plant score",null,"Insufficient evidence",$cutoff],
         ["Data quality",0,"Insufficient evidence",$cutoff]]),
    ciOpportunities: (records("A45") | .[0] |
      .Workflow == "plow · #11" and .Reruns == 2 and .["Est. spend"] == "Unknown"
      and .["Associated estimated USD nano"] == null
      and .["CI URL"] == "https://github.com/fixture/plow/actions/runs/20/attempts/1"
      and .["Evidence path"] == ("d/plow-ci-verifier/ci-cd?viewPanel=panel-24&var-repository=fixture/plow&var-workflow=11&var-cutoff=" + ($cutoff|tostring))
      and .["Window start (UTC)"] == $cutoff-86400000 and .["Source cutoff (UTC)"] == $cutoff)
  } else error("Time and Tokens query errors: " + ($r|map_values(select(.status != 200 or .error != null)|.error)|tostring)) end |
  with_entries(select(.value == false)) | keys |
  if length == 0 then true else error("Time and Tokens assertions failed: " + join(", ")) end
' "$job/time-tokens-frames.json" >/dev/null
