compose start loki
curl -fs --retry 30 --retry-delay 1 --max-time 2 "http://$loki/ready" > /dev/null

native_thread=codex:fixture:native-session
native_run=run:native-turn
native_start=$((start+7000))
native_end=$((start+70000))
jq -nc --arg thread "$native_thread" --argjson start "$native_start" --argjson end "$native_end" '
  def timed($at; $row): [($at|tostring)+"000000",($row+{timestampMs:$at}|tojson)];
  def turn($phase; $id; $at):
    timed($at; {kind:"codex_turn",scope:"fixture",sessionId:"native-session",turnId:"native-turn",rootTurnId:"native-turn",
      phase:$phase,eventId:$id,threadKey:$thread,startedSeconds:($start/1000|floor),completedSeconds:
      (if $phase == "completed" then $end/1000|floor else null end)});
  {streams:[{stream:{plow_source:"codex_history",fixture:"native-turn"},values:[
    turn("started";"native-start";$start),
    timed($start+1000;{kind:"function_call",eventId:"native-call",sessionId:"native-session",callId:"native-call",
      toolName:"exec_command",toolInput:"cargo check"}),
    timed($start+1300;{kind:"function_call_output",eventId:"native-result",sessionId:"native-session",callId:"native-call"}),
    timed($start+10000;{kind:"codex_pr_link",eventId:"native-pr-link",threadId:$thread,sessionId:"native-session",
      repository:"fixture/native",prNumber:"42",linkSource:"created",observedMs:($start+10000)}),
    turn("completed";"native-end";$end)
  ]},{stream:{plow_source:"github_history",fixture:"native-turn"},values:[
    timed($end+10000;{kind:"github_pr",repository:"fixture/native",prNumber:"42",status:"merged",
      eventId:"native-merge",openedMs:($start+10000),mergedMs:($end+10000)})
  ]}]}
' > "$job/native-turn-input.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/native-turn-input.json" "http://$loki/loki/api/v1/push"
# The prior coverage proof cached the closed UTC hour before this start was imported.
compose restart plow-etl
# Publish beyond the seeded legacy timing snapshot so the replay performs a fresh read.
native_cutoff=$(db "SELECT greatest(coalesce(max(cutoff_ms),0),$cutoff)+1 FROM plow_read.thread_trace_publication")
jq -n --argjson cutoff "$native_cutoff" '{cutoffMs:$cutoff}' > "$job/native-turn-roll.json"
curl -fsS --max-time 80 --json @"$job/native-turn-roll.json" \
  "http://$restate/PlowThreadTraces/roll" > "$job/native-turn-publication.json"
jq -e --argjson cutoff "$native_cutoff" '.cutoffMs == $cutoff' "$job/native-turn-publication.json" > /dev/null
curl -fsS --max-time 80 --json @"$job/native-turn-roll.json" \
  "http://$restate/PlowCycleTime/cycleTime" > "$job/native-pr-publication.json"
api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/native-pr-dashboard.json"
jq --arg from "$start" --arg to "$cutoff" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==17) | .targets[0] |
    .rawSql |= (split("${repository:sqlstring}") | join("\u0027fixture/native\u0027")
      | split("${preceding:sqlstring}") | join("\u002750\u0027"))]}
' "$job/native-pr-dashboard.json" > "$job/native-pr-runs.json"
api --json @"$job/native-pr-runs.json" "$origin/api/ds/query" > "$job/native-pr-runs-result.json"
jq -e --arg thread "$native_thread" --arg run "$native_run" '
  .results.A.frames[0].data.values | .[0] == [$thread] and .[1] == [$run]
' "$job/native-pr-runs-result.json" > /dev/null
jq --arg thread "$native_thread" --arg run "$native_run" \
  '.queries[0] |= (.threadId=$thread | .runKey=$run)' "$job/lookup.json" > "$job/native-turn-lookup.json"
api --json @"$job/native-turn-lookup.json" "$origin/api/ds/query" > "$job/native-turn-lookup-result.json"
native_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/native-turn-lookup-result.json")
curl -fsS --max-time 10 "http://$tempo/api/traces/$native_id" > "$job/native-turn-tempo.json"
jq -er '[.. | objects | select(.key? == "plow.evidence.query") | .value.stringValue | fromjson |
  select(.queries[0].expr | contains("codex_turn"))][0] // error("missing turn evidence query")' \
  "$job/native-turn-tempo.json" > "$job/native-turn-replay.json"
api --json @"$job/native-turn-replay.json" "$origin/api/ds/query" > "$job/native-turn-replay-result.json"
jq -e 'any(..|strings; contains("started · native-start")) and any(..|strings; contains("completed · native-end"))' \
  "$job/native-turn-replay-result.json" > /dev/null
