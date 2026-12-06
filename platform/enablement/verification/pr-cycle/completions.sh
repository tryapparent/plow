completion_day=$((cycle_fixture_day + 86400000))
completion_cutoff=$((cycle_cutoff + 9))
jq -nc --argjson day "$completion_day" --argjson cutoff "$completion_cutoff" '
  def timed($at; $row): [($at|tostring)+"000000", ($row | tojson)];
  ($day+3600000) as $work |
  def run($thread; $seen; $end):
    {kind:"t3_activity_run", eventId:$thread, threadKey:$thread, observedMs:$seen, revisionMs:$seen,
     timestampMs:($end // ($day-60000)),
     run:{id:$thread, sessionId:$thread, status:(if $end then "completed" else "running" end),
          startedMs:($day-60000), requestedMs:($day-60000), completedMs:$end}};
  def usage($thread; $at; $total):
    timed($at; {kind:"token_count", eventId:($thread+($total|tostring)), sessionId:$thread, timestampMs:$at,
      provider:"openai", model:"gpt-6.2-sol", lastIncludesReasoning:true,
      last:{input_tokens:500000,cached_input_tokens:400000,cache_write_input_tokens:0,
        output_tokens:100000,total_tokens:600000},
      cumulative:{total_tokens:$total}});
  [{pr:"1",thread:"fixture:recover-completion",at:($work+120000),seen:($work+120001),end:($work+120000)},
   {pr:"2",thread:"fixture:unobserved-completion",at:($work+120000),seen:($cutoff+1),end:($work+120000)},
   {pr:"3",thread:"fixture:observed-running",at:($work+210000),seen:($work+210000),end:null},
   {pr:"4",thread:"fixture:unobserved-running-tail",at:($work+90000),seen:($work+90000),end:null},
   {pr:"5",thread:"fixture:partly-observed-window",at:($work+120000),seen:($work+120000),end:null}] as $prs |
  {streams:[
    {stream:{plow_source:"github_history",fixture:"pr-completions"}, values:[$prs[] |
      timed($work+180000; {kind:"github_pr",repository:"fixture/completions",prNumber:.pr,eventId:.thread,
        status:"merged",timestampMs:($work+180000),openedMs:($work+60000),mergedMs:($work+180000)})]},
    {stream:{plow_source:"t3_history",fixture:"pr-completion-starts"}, values:[$prs[] |
      timed($day-60000; run(.thread;$day-60000;null))]},
    {stream:{plow_source:"t3_history",fixture:"pr-completion-gap"}, values:
      [[(($day-61000)|tostring)+"000000", "{\"kind\":\"t3_activity_run\",\"threadKey\":\"fixture:recover-completion\","]]},
    {stream:{plow_source:"t3_history",fixture:"pr-completions"}, values:([$prs[] |
      timed($work+60000; {kind:"t3_pr_link",repository:"fixture/completions",prNumber:.pr,eventId:(.thread+"-pr"),
        threadId:.thread,observedMs:($work+60000),threadCreatedMs:($day-60000)}),
      if .pr == "3" then
        timed($work+100000; run(.thread;$work+100000;null)),
        timed(.at; (run(.thread;.seen;.end) | .revisionMs=$work+100000)),
        timed(.at+1; (run(.thread;$cutoff+1;.end) | .revisionMs=$work+100000))
      else timed(.at; run(.thread;.seen;.end))
      end] | sort_by(.[0]))},
    {stream:{plow_source:"codex_history",fixture:"pr-completions"}, values:([$prs[] |
      usage(.thread;$work+30000;600000), usage(.thread;$work+90000;1200000)] | sort_by(.[0]))}
  ]}' > "$job/pr-completions.json"
loki_http loki/api/v1/push --json @"$job/pr-completions.json"

# Saturate the broad read on the completion day. The malformed row on the
# previous day gives the broad reader an independent, observable source gap.
for ((offset=0; offset<128; offset+=16)); do
  jq -nc --argjson day "$completion_day" --argjson offset "$offset" '
    ("x" * 140000) as $padding |
    {streams:[{stream:{plow_source:"t3_history",fixture:"pr-completion-noise"},values:
      [range($offset;$offset+16) as $n | ($day+3600000+$n) as $at |
        [($at|tostring)+"000000",({kind:"t3_activity_run",eventId:"fixture:recover-completion",
          threadKey:"fixture:recover-completion",observedMs:$at,revisionMs:$at,timestampMs:($day-60000),
          run:{id:"fixture:recover-completion",sessionId:"fixture:recover-completion",status:"running",
            requestedMs:($day-60000),startedMs:($day-60000)},padding:$padding}|tojson)]]}]}
  ' > "$job/pr-completion-noise.json"
  # Pace the 2.2 MB fixture batches within the shared Loki ingestion limit.
  sleep 1
  loki_http loki/api/v1/push --retry 3 --retry-delay 1 --json @"$job/pr-completion-noise.json"
done

completion_request=$(jq -nc --argjson cutoff "$completion_cutoff" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$completion_request" delivery-cycle-completions > "$job/pr-completions-receipt.json"
completion_samples=$(postgres "SELECT pr_number,status,spend_status,priced_requests,
  observed_before_open_usd_nano,observed_after_open_usd_nano
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/completions' ORDER BY pr_number")
[[ $completion_samples == $'1|measured|measured|2|1980000000|1980000000\n2|measured|missing-usage|0||\n3|measured|measured|2|1980000000|1980000000\n4|measured|ambiguous|1||\n5|measured|partial-usage|2|1980000000|1980000000' ]]
[[ $(postgres "SELECT thread_partial,usage_partial FROM plow_read.repository_plant_cohorts
  WHERE repository='fixture/completions' AND preceding='50'") == 't|f' ]]
