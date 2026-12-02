cycle_cutoff=$(( ($(date +%s%3N) / 3600000 + 1) * 3600000 + 1 ))
cycle_request=$(jq -nc --argjson cutoff "$cycle_cutoff" '{cutoffMs:$cutoff}')
cycle_fixture_day=$((cycle_cutoff / 86400000 * 86400000 - 4 * 86400000))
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
