execution_cutoff=$((cycle_cutoff + 10))
jq -nc --argjson cutoff "$execution_cutoff" --argjson day "$((cycle_fixture_day + 172800000))" '
  def timed($at; $row): [($at|tostring)+"000000", ($row | tojson)];
  def run($at; $seen; $sample; $suffix; $status; $started; $completed):
    timed($at; {kind:"t3_activity_run", eventId:($sample.thread+$suffix), threadKey:$sample.thread,
      timestampMs:$at, observedMs:$seen, revisionMs:$seen,
      run:{id:($sample.thread+$suffix), sessionId:$sample.thread, status:$status,
        requestedMs:($sample.open-60000), startedMs:$started, completedMs:$completed}});
  def usage($sample; $at; $total):
    timed($at; {kind:"token_count", eventId:($sample.thread+($total|tostring)), sessionId:$sample.thread,
      timestampMs:$at, provider:"openai", model:"gpt-6.2-sol", lastIncludesReasoning:true,
      last:{input_tokens:500000,cached_input_tokens:400000,cache_write_input_tokens:0,
        output_tokens:100000,total_tokens:600000}, cumulative:{total_tokens:$total}});
  [range(1;7) as $n | {pr:($n|tostring),thread:("fixture:execution-"+($n|tostring)),
    open:($day+3600000+$n*600000)}] as $prs |
  {streams:[
    {stream:{plow_source:"github_history",fixture:"pr-execution"},values:[$prs[] |
      timed(.open+120000; {kind:"github_pr",repository:"fixture/execution",prNumber:.pr,eventId:.thread,
        status:"merged",timestampMs:(.open+120000),openedMs:.open,mergedMs:(.open+120000)})]},
    {stream:{plow_source:"t3_history",fixture:"pr-execution"},values:([$prs[] as $r |
      timed($r.open; {kind:"t3_pr_link",repository:"fixture/execution",prNumber:$r.pr,
        eventId:($r.thread+"-pr"),threadId:$r.thread,observedMs:$r.open,threadCreatedMs:($r.open-60000)}),
      run($r.open+90000;$r.open+90000;$r;"-work";"completed";$r.open-60000;$r.open+90000),
      (if $r.pr == "4" then empty
       else run($r.open-60000;(if $r.pr == "5" then $cutoff+1 else $r.open-60000 end);
         $r;"-other";"queued";null;null) end),
      (if $r.pr == "2" then
         run($r.open-60000;$cutoff+1;$r;"-other";"queued";null;null)
         | .[0] = (($r.open-60001|tostring)+"000000")
       else empty end),
      (if $r.pr == "1" then empty
       elif $r.pr == "3" then run($r.open+70000;$r.open+70000;$r;"-other";"completed";$r.open-45000;$r.open+70000)
       else run($r.open+70000;$r.open+70000;$r;"-other";"cancelled";null;$r.open+70000) end),
      (if $r.pr == "6" then run($r.open-45000;$r.open-45000;$r;"-other";"running";$r.open-45000;null)
       else empty end)] | sort_by(.[0]))},
    {stream:{plow_source:"codex_history",fixture:"pr-execution"},values:([$prs[] |
      usage(.;.open-30000;600000),usage(.;.open+30000;1200000)] | sort_by(.[0]))}
  ]}' > "$job/pr-execution.json"
loki_http loki/api/v1/push --json @"$job/pr-execution.json"

execution_request=$(jq -nc --argjson cutoff "$execution_cutoff" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$execution_request" delivery-cycle-execution > "$job/pr-execution-receipt.json"
execution_samples=$(postgres "SELECT pr_number,status,spend_status,priced_requests,
  observed_before_open_usd_nano,observed_after_open_usd_nano
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/execution' ORDER BY pr_number")
[[ $execution_samples == $'1|measured|measured|2|1980000000|1980000000\n2|measured|measured|2|1980000000|1980000000\n3|measured|ambiguous|0||\n4|measured|ambiguous|0||\n5|measured|ambiguous|0||\n6|measured|ambiguous|0||' ]]
