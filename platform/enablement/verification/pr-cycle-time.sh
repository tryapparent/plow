cycle_cutoff=$(( ($(date +%s%3N) / 3600000 + 1) * 3600000 + 1 ))
cycle_request=$(jq -nc --argjson cutoff "$cycle_cutoff" '{cutoffMs:$cutoff}')
# Anchor delivery receipts to the ETL run day so their clocks stay in the past.
cycle_fixture_midnight=$((rolling_cutoff / 86400000 * 86400000))
# Keep all four chart days before the merge-trigger fixtures, even when the cutoff rolls into tomorrow UTC.
cycle_fixture_day=$((cycle_cutoff / 86400000 * 86400000 - 5 * 86400000))
jq -nc --argjson day "$cycle_fixture_day" '
  def receipt($repo; $number; $at; $elapsed; $status; $id):
    [($at|tostring)+"000000",
     ({kind:"github_pr", repository:$repo, prNumber:($number|tostring), eventId:$id, status:$status,
       timestampMs:$at, openedMs:(if $elapsed == null then null else $at-$elapsed end),
       mergedMs:(if $status == "merged" then $at else null end)}|tojson)];
  ($day + 43200000) as $base |
  {streams:[{stream:{plow_source:"github_history",fixture:"pr-cycle-time"}, values:(
    [range(1;21) | . as $i |
      receipt("fixture/plow"; $i; $base+$i+(if $i == 20 then 3600000 else 0 end); $i*300000; "merged"; "merge-"+($i|tostring))] +
    [receipt("fixture/plow"; 1; $base+1; 300000; "merged"; "merge-1-revision"),
     receipt("fixture/plow"; 21; $base+21; 5000; "open"; "open"),
     receipt("fixture/plow"; 22; $base+22; 5000; "closed"; "closed"),
     receipt("fixture/plow"; 23; $base+23; null; "merged"; "missing-open"),
     receipt("fixture/plow"; 24; $base+24; -1; "merged"; "reversed-clocks"),
     receipt("fixture/plow"; 25; $base+25; 5000; "merged"; "conflict-a"),
     receipt("fixture/plow"; 25; $base+25; 5001; "merged"; "conflict-b")] +
    [range(1;21) | . as $i |
      receipt("fixture/other"; $i; $base+86400000+$i; $i*360000; "merged"; "other-"+($i|tostring))] +
    [receipt("fixture/plow"; 26; $base+259200000; 1800000; "merged"; "after-gap")]
  )|sort_by(.[0])}]} ' > "$job/pr-cycle-evidence.json"
loki_http loki/api/v1/push --json @"$job/pr-cycle-evidence.json"
invoke PlowCycleTime/cycleTime "$cycle_request" cycle-first > "$job/pr-cycle-first.json"
invoke PlowCycleTime/cycleTime "$cycle_request" cycle-replay > "$job/pr-cycle-replay.json"
diff -u "$job/pr-cycle-first.json" "$job/pr-cycle-replay.json"
older_cycle=$(jq -nc --argjson cutoff "$((cycle_cutoff - 1))" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$older_cycle" cycle-older > "$job/pr-cycle-older.json"
[[ $(postgres "SELECT cutoff_ms FROM plow_load.pr_cycle_time") == "$cycle_cutoff" ]]
[[ $(postgres "SELECT count(*) FROM plow_read.pr_cycle_time") == 28 ]]
[[ $(postgres "SELECT merged_count, sample_count, p99_ms FROM plow_read.pr_cycle_time
  WHERE day_utc = to_timestamp($cycle_fixture_day / 1000.0)") == '23|20|6000000' ]]

jq '{dashboard:.}' dashboard/fixtures/archived-dashboards/plow-pr-cycle-time.json > "$job/pr-cycle-dashboard.json"
jq -c --arg from "$cycle_fixture_day" --arg to "$((cycle_fixture_day + 345600000 - 1))" '
  {from:$from,to:$to,queries:.dashboard.panels[0].targets}
' "$job/pr-cycle-dashboard.json" > "$job/pr-cycle-query.json"
grafana_api ds/query --json @"$job/pr-cycle-query.json" > "$job/pr-cycle-grafana.json"
jq -e '
  any(.results.A.frames[]; (.schema.fields | map(.name)) == ["Time","p50","p90","p95"] and
    .data.values[1:] == [[3000000,3600000,null,1800000],[5400000,6480000,null,1800000],[5700000,6840000,null,1800000]]) and
  any(.results.B.frames[]; .schema.fields[1].name == "Merged PRs (partial evidence)" and .data.values[1] == [23,20,0,1])
' "$job/pr-cycle-grafana.json"
jq -c --arg from "$cycle_fixture_day" --arg to "$((cycle_fixture_day + 86400000 - 1))" '
  {from:$from,to:$to,queries:.dashboard.panels[0].targets}
' "$job/pr-cycle-dashboard.json" > "$job/pr-cycle-hour-query.json"
grafana_api ds/query --json @"$job/pr-cycle-hour-query.json" > "$job/pr-cycle-hour-grafana.json"
jq -e '
  .results.A.frames[0].data.values[0] | length == 24
' "$job/pr-cycle-hour-grafana.json"
jq -e '
  .results.A.frames[0].data.values[1:] | map(.[11:15]) ==
    [[null,3000000,4500000,null],[null,5400000,5700000,null],[null,5700000,5850000,null]]
' "$job/pr-cycle-hour-grafana.json"
jq -e '
  .results.B.frames[0].data.values[1] | .[11:15] == [0,22,1,0] and add == 23
' "$job/pr-cycle-hour-grafana.json"

jq -nc --argjson cutoff "$cycle_cutoff" --argjson midnight "$cycle_fixture_midnight" '
  def timed($at; $row): [($at|tostring)+"000000",($row+{timestampMs:$at,observedMs:$at,revisionMs:$at}|tojson)];
  def merge($repo; $pr; $at):
    timed($at;{kind:"github_pr",repository:$repo,prNumber:$pr,eventId:($repo+":"+$pr),status:"merged",
      openedMs:($at-90000),mergedMs:$at});
  def run($sample; $suffix; $request; $start; $end):
    timed($end;{kind:"t3_activity_run",eventId:($sample.thread+$suffix),threadKey:$sample.thread,
      run:{id:($sample.thread+$suffix),status:"completed",sessionId:$sample.session,
        requestedMs:$request,startedMs:$start,completedMs:$end}});
  def usage($sample; $offset; $total):
    timed($sample.start+$offset;{kind:"token_count",eventId:($sample.session+"-"+($total|tostring)),
      sessionId:$sample.session,model:(if ($sample.pr|tonumber)<=5 then "gpt-6.2-astra" else "gpt-6.2-sol" end),
      provider:"openai",lastIncludesReasoning:true,cumulative:{total_tokens:($total*4000)},
      last:{input_tokens:500000,cached_input_tokens:400000,cache_write_input_tokens:0,
        output_tokens:100000,reasoning_output_tokens:72000,total_tokens:600000}});
  ["fixture/cycles","fixture/phase-pairs","fixture/unpaired-spend"] as $repos |
  [$repos[] as $repo | range(1;12) | . as $i |
    (if $i <= 5 then 9 else 2 end) as $days |
    ($midnight-$days*86400000+43200000+$i*3600000) as $merged |
    (if $repo == "fixture/cycles" then "cycle" else ($repo | split("/")[1]) end) as $key |
    {repo:$repo,pr:($i|tostring), thread:("fixture:"+$key+"-"+($i|tostring)),
      session:("fixture-"+$key+"-session-"+($i|tostring)),
      merged:$merged, start:($merged-(if $days==9 then 720000 else 480000 end))}] as $pr |
  {streams:[
    {stream:{plow_source:"github_history",fixture:"delivery-cycles"},values:
      ([$pr[] | merge(.repo;.pr;.merged)] +
       [merge("fixture/coverage";"1";$midnight-3600000)] +
       # The cutoff midnight can be in the future during the final UTC hour.
       [range(1;513) as $number | merge("fixture/merge-count";($number|tostring);$midnight-3600000-$number)]
       | sort_by(.[0]))},
    {stream:{plow_source:"t3_history",fixture:"delivery-cycles"},values:
      ([$pr[] as $sample |
        timed($sample.start+240000;{kind:"t3_human_input",eventId:($sample.thread+"-human"),
          threadKey:$sample.thread,t3RunId:($sample.thread+"-resumed")}),
        run($sample;"-first";$sample.start;$sample.start;$sample.start+60000),
        run($sample;"-resumed";$sample.start+240000;$sample.start+245000;$sample.merged-1000),
        {kind:"t3_pr_link",eventId:($sample.thread+"-link"),
          threadId:$sample.thread,repository:$sample.repo,prNumber:$sample.pr,threadCreatedMs:$sample.start} as $link |
        timed($sample.merged-80000;$link),
        (timed($sample.merged-79000;$link) | .[1] |= (fromjson | .observedMs = $cutoff+5000 | tojson))] | sort_by(.[0]))},
    {stream:{plow_source:"codex_history",fixture:"delivery-cycles"},values:
      ([$pr[] as $sample |
        def before: usage($sample;30000;150);
        def after: usage($sample;$sample.merged-$sample.start-90000;300);
        if $sample.repo == "fixture/phase-pairs" and $sample.pr == "7" then
          before | .[1] |= (fromjson | .model = "gpt-6.2-astra" | tojson)
        elif $sample.repo == "fixture/unpaired-spend" and $sample.pr != "1" then
          if $sample.pr == "6" then before elif $sample.pr == "7" then after else empty end
        else before, after, usage($sample;$sample.merged-$sample.start+1000;450) end] | sort_by(.[0]))}
  ]}' > "$job/pr-delivery-cycle-evidence.json"
loki_http loki/api/v1/push --json @"$job/pr-delivery-cycle-evidence.json"
delivery_request=$(jq -nc --argjson cutoff "$((cycle_cutoff + 1))" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$delivery_request" delivery-cycle-first > "$job/pr-delivery-cycle-first.json"
invoke PlowCycleTime/cycleTime "$delivery_request" delivery-cycle-replay > "$job/pr-delivery-cycle-replay.json"
diff -u "$job/pr-delivery-cycle-first.json" "$job/pr-delivery-cycle-replay.json"
delivery_periods=$(postgres "SELECT period,merged_count,timed_count,average_elapsed_ms,comparison_status,direction
  FROM plow_read.repository_pr_cycle_time WHERE repository='fixture/cycles' ORDER BY period")
[[ $delivery_periods == $'baseline|5|5|540000|comparable|improved\nrecent|6|6|300000|comparable|improved' ]]
delivery_sample=$(postgres "SELECT elapsed_ms,human_wait_ms,adjusted_elapsed_ms
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/cycles' AND pr_number='6'")
[[ $delivery_sample == '480000|180000|300000' ]]
delivery_phases=$(postgres "SELECT before_open_adjusted_ms,after_open_adjusted_ms,
  observed_before_open_usd_nano,observed_after_open_usd_nano,observed_total_usd_nano
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/cycles' AND pr_number='6'")
[[ $delivery_phases == '210000|90000|1980000000|1980000000|3960000000' ]]
delivery_partial=$(postgres "SELECT merged_count,timed_count,unlinked_count,comparison_status
  FROM plow_read.repository_pr_cycle_time WHERE repository='fixture/coverage' AND period='recent'")
[[ $delivery_partial == '1|0|1|partial-evidence' ]]
delivery_spend=$(postgres "SELECT period,priced_count,average_usd_nano,spend_comparison_status,spend_direction
  FROM plow_read.repository_pr_cycle_time WHERE repository='fixture/cycles' ORDER BY period")
[[ $delivery_spend == $'baseline|5|15840000000|comparable|improved\nrecent|6|3960000000|comparable|improved' ]]

plant=$(postgres "SELECT plant_bps,quality_bps,time_before_bps,time_after_bps,spend_before_bps,spend_after_bps
  FROM plow_read.repository_plant WHERE repository='fixture/cycles'")
[[ $plant == '6111|1833|5952|5000|6452|6452' ]]
phase_pairs=$(postgres "SELECT plant_bps,quality_bps,spend_before_bps,spend_after_bps,
  recent #>> '{spendBefore,count}',recent #>> '{spendAfter,count}'
  FROM plow_read.repository_plant WHERE repository='fixture/phase-pairs'")
[[ $phase_pairs == '6043|1792|6154|6316|10|9' ]]
unpaired_spend=$(postgres "SELECT plant_bps IS NULL,quality_bps,spend_before_bps,spend_after_bps,
  recent #>> '{spendBefore,count}',recent #>> '{spendAfter,count}'
  FROM plow_read.repository_plant WHERE repository='fixture/unpaired-spend'")
[[ $unpaired_spend == 't|1083|8000|8000|1|1' ]]
plant_missing=$(postgres "SELECT plant_bps IS NULL,quality_bps
  FROM plow_read.repository_plant WHERE repository='fixture/coverage'")
[[ $plant_missing == 't|0' ]]
plant_counts=$(postgres "SELECT preceding,recent->>'prs',prior->>'prs',quality_bps
  FROM plow_read.repository_plant_cohorts WHERE repository='fixture/merge-count' ORDER BY preceding")
[[ $plant_counts == $'100|10|100|0\n50|10|50|0\n500|10|500|0\nall|10|502|0' ]]
source platform/enablement/verification/pr-cycle/overview.sh
for preceding in 50 100 500 all; do
  jq --arg repository "'fixture/cycles'" --arg preceding "'$preceding'" '
    [.panels[] | select(.id==50) | .targets[] | .rawSql |= (
      split("${repository:sqlstring}") | join($repository)
      | split("${preceding:sqlstring}") | join($preceding))] |
    {from:"now-24h",to:"now",queries:.}
  ' dashboard/dashboards/plow-time-tokens.json > "$job/plant-query.json"
  grafana_api ds/query --json @"$job/plant-query.json" | jq -e --arg preceding "$preceding" '
    .results.A.frames[0].data.values as $values |
    ({"50":18.33,"100":10,"500":2.16,"all":100}[$preceding]) as $quality |
    $values[1] == [61.11,$quality]
      and ($values[3][0] | fromjson | .prs) == 10
      and ($values[4][0] | fromjson | .prs) == 1
      and $values[6] == [$preceding,$preceding]'
done

jq '
  [.streams[].values[] | . as [$at,$line] | ($line|fromjson) |
    select(.kind=="t3_pr_link" and .threadId=="fixture:cycle-6") |
    [$at, (. + {eventId:"shared-unmerged-link",repository:"fixture/unmerged",prNumber:"42"} | tojson)]] |
  {streams:[{stream:{plow_source:"t3_history",fixture:"delivery-cycles-shared"},values:.}]}
' "$job/pr-delivery-cycle-evidence.json" > "$job/pr-shared-thread-evidence.json"
loki_http loki/api/v1/push --json @"$job/pr-shared-thread-evidence.json"
shared_request=$(jq -nc --argjson cutoff "$((cycle_cutoff + 2))" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$shared_request" delivery-cycle-shared > "$job/pr-delivery-cycle-shared.json"
delivery_shared=$(postgres "SELECT adjusted_elapsed_ms,estimated_usd_nano IS NULL,spend_status,sequential_spend_usd_nano IS NULL
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/cycles' AND pr_number='6'")
[[ $delivery_shared == '300000|t|ambiguous|t' ]]

source platform/enablement/verification/pr-cycle/sequence.sh
source platform/enablement/verification/pr-cycle/ownership.sh
source platform/enablement/verification/pr-cycle/completions.sh
source platform/enablement/verification/pr-cycle/execution.sh

verify_repository_rename
