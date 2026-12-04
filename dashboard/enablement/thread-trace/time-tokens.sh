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
    timed(9000; {kind:"github_pr",eventId:"tt-compound-merge",repository:"fixture/compound-operations",
      prNumber:"16",status:"merged",openedMs:($start+2000),mergedMs:($start+9000)}),
    attempt("20";"1";"failure";9000), attempt("20";"2";"success";10000)
  ]},{stream:{plow_source:"t3_history",fixture:"time-tokens"},values:[
    timed(8000; {kind:"t3_pr_link",eventId:"tt-compound-link",threadId:"fixture:compound-command",
      repository:"fixture/compound-operations",prNumber:"16",threadCreatedMs:($start+1000),
      observedMs:($start+8000),revisionMs:($start+8000)})
  ]}]}' > "$job/time-tokens-evidence.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' --json @"$job/time-tokens-evidence.json" "http://$loki/loki/api/v1/push"
for publication in PlowSpend/roll PlowCycleTime/cycleTime; do
  curl -fsS --max-time 90 --json @"$job/roll.json" "http://$restate/$publication" > "$job/${publication%%/*}.json"
done

api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/time-tokens-dashboard.json"
jq -e '.meta.provisioned and all(.dashboard.panels[].targets[]?; .scenarioId == null)' "$job/time-tokens-dashboard.json" >/dev/null
jq -e '.dashboard |
    .time == {from:"now-24h",to:"now"}
    and (.description | contains("preceding PR count"))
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
    | select(.datasource.uid=="plow-runtime-postgres") | .refId += ($panel | tostring)
    | .rawSql |= (split("${repository:sqlstring}") | join($repo)
      | split("${preceding:sqlstring}") | join($preceding))] + [$recovery | .refId = "A45"])}
' "$job/time-tokens-dashboard.json" > "$job/time-tokens-queries.json"
api --json @"$job/time-tokens-queries.json" "$origin/api/ds/query" > "$job/time-tokens-frames.json"
[[ $(db "SELECT EXISTS (SELECT FROM plow_read.thread_critical_path WHERE classification = 'scheduled_wait')
  AND NOT EXISTS (SELECT FROM plow_read.critical_path_by_activity WHERE classification IN ('scheduled_wait','human_wait'))
  AND (SELECT sum(duration_ms) FROM plow_read.critical_path_by_activity) =
      (SELECT sum(end_ms-start_ms) FROM plow_read.thread_critical_path
       WHERE classification NOT IN ('scheduled_wait','human_wait'))") == t ]]
jq -e --argjson cutoff "$cutoff" '
  .results as $r |
  def rows($query): $r[$query].frames[0].data.values | transpose;
  def records($query):
    [$r[$query].frames[0].schema.fields[].name] as $names |
    rows($query) | map(. as $row | [range($names|length) | {key:$names[.],value:$row[.]}] | from_entries);
  (rows("A13") | map(.[2:4])) as $blocks |
  if all($r[]; .status == 200 and .error == null) then {
    prChartTargets: ($r | has("A56") and has("B56")),
    prCoverage: (rows("A11") == [[1,0,0,0,"0 of 1 PRs","0 of 0 PRs",null,0]]
      and rows("A32") == [rows("A11")[0][:6]]),
    prRegressions: (all(["A16","A44"][]; rows(.) == [["Insufficient PR evidence",null,null,null,null,null,null,0,0]])),
    threadTimeline: (any($blocks[]; . == ["fixture:thread-selected", "run:fixture-run"])
      and ([$blocks[] | select(.[0] == "fixture:critical-overlap") | .[1]] | unique
        | index("run:scheduled-run") != null and index("run:handoff-run") != null)),
    runningThread: ((rows("A13") | map(select(.[3] == "run:observed-running") | .[:6])) ==
      [[$cutoff-15000,$cutoff-7000,"fixture:observed-running","run:observed-running","Review a running thread","running"]]),
    cardRun: (rows("A17") | length == 1 and .[0][0:4] == [null,null,"Thread unavailable","#15"]),
    prDurationSamples: (rows("A15") | length == 1 and .[0][0:2] == ["#15",120000]),
    prCadence: (rows("A19") | length == 1 and .[0][0:2] == ["#15",null]),
    unrelatedOperations: (rows("A12") == [] and rows("A31") == []),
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
