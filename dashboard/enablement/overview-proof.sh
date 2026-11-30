overview_query() {
  local uid=$1 panel=$2 name=$3 snapshot=${4-63} category=${5:-} from=${6:-now-7d} to=${7:-now} step=${8:-1000}
  jq -ce --argjson panel "$panel" --arg snapshot "'$snapshot'" --arg category "'$category'" --arg from "$from" --arg to "$to" --argjson step "$step" '
    {from:$from,to:$to,queries:[.dashboard.panels[]|select(.id==$panel)|.targets[0]|
    .intervalMs = $step | .rawSql |= (gsub("\\$\\{overview:sqlstring\\}"; $snapshot) | gsub("\\$\\{category:sqlstring\\}"; $category))]}
  ' "$job/$uid.json" > "$job/$name-request.json"
  api -H 'Content-Type: application/json' --data-binary @"$job/$name-request.json" "$origin/api/ds/query" > "$job/$name.json"
  jq -ce '.results.A | select(.status == 200) | .frames[0] |
    [.schema.fields[].name] as $names | .data.values as $values |
    [range(0; $names | length) | {key:$names[.], value:$values[.]}] | from_entries' "$job/$name.json"
}

api "$origin/api/dashboards/uid/plow-overview" > "$job/plow-overview.json"
api "$origin/api/dashboards/uid/plow-runtime-breakdown" > "$job/plow-runtime-breakdown.json"
api "$origin/api/dashboards/uid/plow-pr-cycle-time" > "$job/plow-pr-cycle-time.json"
jq -e --slurpfile cycle "$job/plow-pr-cycle-time.json" '
  .meta.provisioned and .dashboard.time == {from:"now-24h",to:"now"}
  and .dashboard.timepicker.hidden == false
  and any(.dashboard.links[]; .title == "Plow health")
  and any(.dashboard.links[]; .title == "Runtime ranking")
  and any(.dashboard.panels[]; .type == "marcusolsson-treemap-panel")
  and any(.dashboard.panels[]; .id == 10 and .datasource.uid == "grafana"
    and .targets == [{refId:"A",queryType:"snapshot",snapshot:[]}]
    and (.options.defaultContent | contains("<h1>plow</h1>")))
  and any(.dashboard.panels[]; .id == 11 and (.transformations | map(.id)) == ["filterByValue","calculateField"]
    and .title == "Time spent on model calls (%)"
    and .fieldConfig.defaults.custom.lineInterpolation == "smooth"
    and .fieldConfig.defaults.custom.showPoints == "never"
    and .transformations[0].options.filters[0].config.id == "isNotNull"
    and .transformations[0].options.filters[0].fieldName == "Provider run share"
    and .transformations[1].options == {alias:"5% trailing average",mode:"windowFunctions",replaceFields:true,
      window:{field:"Provider run share",reducer:"mean",windowAlignment:"trailing",
        windowSize:0.05,windowSizeMode:"percentage"}})
  and any(.dashboard.panels[]; .id == 12 and .title == "Delivery critical path"
    and .options.textField == "Activity" and .options.sizeField == "Elapsed time")
  and ([.dashboard.panels[] | [.id, .gridPos.x, .gridPos.y]] ==
    [[10,0,0],[11,0,4],[12,8,4],[15,0,14],[13,13,14],[14,0,26]])
  and (.dashboard.panels as $panels |
    ($panels[] | select(.id == 13)) as $timeline |
    ($panels[] | select(.id == 15)) as $embedded |
    $timeline.timeFrom == null and $timeline.timeShift == null
    and $embedded.timeFrom == null and $embedded.timeShift == null
    and ($embedded | del(.id, .gridPos)) ==
      ($cycle[0].dashboard.panels[0] | del(.id, .gridPos)))
' "$job/plow-overview.json" > /dev/null
jq -e '.meta.provisioned and .meta.folderTitle == "Drill-downs"' "$job/plow-runtime-breakdown.json" > /dev/null

for days in 7 28; do
  jq -c --arg from "now-${days}d" '
    {from:$from,to:"now",queries:(.dashboard.panels[] | select(.id == 15) | .targets)}
  ' "$job/plow-overview.json" > "$job/overview-cycle-$days-request.json"
  api -H 'Content-Type: application/json' --data-binary @"$job/overview-cycle-$days-request.json" \
    "$origin/api/ds/query" > "$job/overview-cycle-$days.json"
done
jq -e --slurpfile short "$job/overview-cycle-7.json" '
  .results.A.frames[0].data.values[1:] ==
    [[3000000,3300000,null,2700000],[5400000,5940000,null,4140000],[5700000,6270000,null,4320000]]
  and $short[0].results.A.frames[0].data.values[1:] ==
    [[3000000,3600000,null,1800000],[5400000,6480000,null,1800000],[5700000,6840000,null,1800000]]
  and .results.B.frames[0].data.values[1] == [20,20,0,1]
  and .results.B.frames[0].data.values == $short[0].results.B.frames[0].data.values
' "$job/overview-cycle-28.json" > /dev/null
cycle_hour_start=$(sql -c "SELECT extract(epoch FROM (min(day_utc) + interval '12 hours'))::bigint * 1000 FROM plow_read.pr_cycle_time")
jq -c --arg from "$cycle_hour_start" --arg to "$((cycle_hour_start + 86400000))" '
  {from:$from,to:$to,queries:(.dashboard.panels[] | select(.id == 15) | .targets)}
' "$job/plow-overview.json" > "$job/overview-cycle-hours-request.json"
api -H 'Content-Type: application/json' --data-binary @"$job/overview-cycle-hours-request.json" \
  "$origin/api/ds/query" > "$job/overview-cycle-hours.json"
jq -e --argjson start "$cycle_hour_start" '
  .results.A.frames[0].data.values ==
    [[$start+39600000,$start+43200000,$start+46800000,$start+50400000],
     [3000000,3300000,null,3000000],[5400000,5940000,null,5340000],[5700000,6270000,null,5820000]]
  and .results.B.frames[0].data.values[1] == [20,10,0,10]
' "$job/overview-cycle-hours.json" > /dev/null

overview_query plow-overview 11 overview-share | jq -e '.["Provider run share"] == [0.61,0.59,0.71,0.66,0.625,null,0.75]' > /dev/null
overview_query plow-overview 11 overview-share-day 63 "" now-24h |
  jq -e '.["Provider run share"] == [0.625,null,0.75]' > /dev/null
overview_query plow-overview 12 overview-critical-path | jq -e '
  .Activity == ["Model call","unlabeled","Waiting for human input","Command execution"]
  and .["Elapsed time"] == [180000,180000,120000,60000]
  and (.["Share of elapsed time"] as $share | ($share | length == 4) and ($share[0] == $share[1]) and ($share | add | . > 0.999999 and . < 1.000001))
  and ._color == [0,1,2,1]
' > /dev/null
critical_cutoff=$(sql -c 'SELECT cutoff_ms FROM plow_read.thread_trace_publication')
overview_query plow-overview 12 overview-critical-path-clipped 63 "" "$((critical_cutoff-210000))" | jq -e '
  .Activity == ["unlabeled","Waiting for human input","Command execution","Model call"]
  and .["Elapsed time"] == [180000,90000,60000,30000]
  and (.["Share of elapsed time"][0] == 0.5 and .["Share of elapsed time"][1] == 0.25)
' > /dev/null
overview_query plow-overview 12 overview-critical-path-empty 63 "" "$critical_cutoff" |
  jq -e 'length == 0' > /dev/null
overview_query plow-overview 14 overview-command-breakdown | jq -e '
  .Rank == [1,2,3,4]
  and .Category == ["Compound shell invocation","GitHub Actions operation","Git inspection","File inspection"]
  and .Runtime == [54000,26000,8000,3000] and .Executions == [2,1,1,1]
  and .Threads == ["2 / 10","1 / 10","1 / 10","1 / 10"]
  and .Coverage == ["Partial","Partial","Partial","Partial"]
  and ._selection[0] == "41:Compound shell invocation"
' > /dev/null
overview_query plow-overview 14 overview-command-breakdown-before-ranking 56 |
  jq -e 'length == 0' > /dev/null
sql -c "INSERT INTO plow_read.thread_critical_path VALUES
  ('fixture-ended', 'unlabeled', $((critical_cutoff-60000)), $critical_cutoff)" > /dev/null
overview_query plow-overview 13 overview-threads | jq -e --argjson cutoff "$critical_cutoff" '
  .["Thread key"] == ["fixture-a","fixture-a","fixture-b","fixture-b","fixture-a","fixture-b","fixture-unknown","fixture-missing"]
  and .Thread[0:6] == [range(6) | "Fixture thread"]
  and (.Thread[6] | endswith("Status unknown"))
  and (.Thread[7] | endswith("No path data"))
  and .Classification[0:4] == ["model_call","human_wait","model_call","command_execution"]
  and .Classification[4:] == ["unlabeled","unlabeled",null,null]
  and .Minutes == [2,2,1,1,1,2,null,null]
  and .time[0] == ($cutoff - 360000) and .timeend[5] == $cutoff
  and .time[6:] == .timeend[6:]
' > /dev/null
overview_query plow-overview 13 overview-threads-clipped 63 "" "$((critical_cutoff-210000))" "$((critical_cutoff-90000))" |
  jq -e --argjson cutoff "$critical_cutoff" '
    .["Thread key"] == ["fixture-a","fixture-b","fixture-b","fixture-a","fixture-b"]
    and .Minutes == [1.5,0.5,1,0.5,0.5]
    and .time[0:2] == [($cutoff-210000),($cutoff-210000)]
    and .timeend[3:5] == [($cutoff-90000),($cutoff-90000)]
  ' > /dev/null
overview_query plow-overview 13 overview-threads-empty 63 "" "$((critical_cutoff-480000))" "$((critical_cutoff-360000))" |
  jq -e 'length == 0' > /dev/null
sql -c "DELETE FROM plow_read.thread_critical_path WHERE thread_key = 'fixture-ended'" > /dev/null
sql <<SQL > /dev/null
INSERT INTO plow_read.thread_critical_path
SELECT 'fixture-a', classification, $critical_cutoff + start_ms, $critical_cutoff + end_ms
FROM (VALUES
  ('human_wait', -800000, -710000),
  ('command_execution', -710000, -690000),
  ('model_call', -690000, -670000),
  ('tool_call', -670000, -650000),
  ('model_call', -650000, -630000),
  ('unlabeled', -630000, -610000),
  ('tool_call', -600000, -580000),
  ('command_execution', -580000, -560000)
) AS fixture(classification,start_ms,end_ms);
SQL
overview_query plow-overview 13 grouped 63 "" "$((critical_cutoff-800000))" "$((critical_cutoff-550000))" 10000 |
  jq -e --argjson cutoff "$critical_cutoff" '
    .Classification == ["human_wait","model_call","tool_call"]
    and .time == [($cutoff-800000),($cutoff-710000),($cutoff-600000)]
    and .timeend == [($cutoff-710000),($cutoff-610000),($cutoff-560000)]
    and (.["Activity breakdown"][1] | startswith("model_call 40.000s"))
  ' > /dev/null
overview_query plow-overview 13 zoomed 63 "" "$((critical_cutoff-800000))" "$((critical_cutoff-550000))" 1000 |
  jq -e '.Classification == ["human_wait","command_execution","model_call","tool_call","model_call","unlabeled","tool_call","command_execution"]' > /dev/null
sql -c "DELETE FROM plow_read.thread_critical_path WHERE start_ms < $((critical_cutoff-500000))" > /dev/null
overview_query plow-runtime-breakdown 12 overview-breakdown | jq -e '
  .Operation == ["Command execution","verify · Job execution","Tool call","Provider run","verify · Job queue","Unmeasured operation"]
  and .Runtime == [2880000,2160000,900000,720000,420000,null] and .Intervals == [6,2,3,3,2,1]
' > /dev/null
overview_query plow-runtime-breakdown 13 overview-observations | jq -e '
  .["Status at cutoff"] == ["running","waiting_for_approval","running","unknown"]
  and (.["Observed at"] | length == 4) and (.["Overview cutoff"] | unique | length == 1)
' > /dev/null
overview_query plow-runtime-breakdown 12 overview-pinned 61 | jq -e '.Operation == ["Old operation"] and .Runtime == [1200000]' > /dev/null
overview_query plow-runtime-breakdown 12 overview-default "" | jq -e '.Operation[0] == "Command execution" and .Runtime[0] == 2880000' > /dev/null
overview_query plow-runtime-breakdown 15 overview-command-classes 63 | jq -e '
  .Classification == ["File inspection","Git inspection","Rust test","Unclassified"]
  and .["Measured runtime"] == [null,100,20,5] and .["Estimated runtime"] == [120,null,null,null]
  and .["Measured commands"] == [0,1,1,1] and .["Estimated parts"] == [2,0,0,0]
' > /dev/null
overview_query plow-runtime-breakdown 15 overview-command-classes-old 61 | jq -e 'length == 0' > /dev/null
overview_query plow-runtime-breakdown 15 overview-command-classes-ci 63 4349 | jq -e 'length == 0' > /dev/null
overview_query plow-runtime-breakdown 14 overview-category 63 4349 | jq -e '.Path == ["verify · Job execution","verify · Job queue"] and .Runtime == [36,7]' > /dev/null
overview_query plow-runtime-breakdown 14 overview-excluded-category 63 4f7574736964652072756e73 |
  jq -e 'length == 0' > /dev/null
printf 'Grafana Viewer frames matched prepared overview snapshots, pinned links and unmeasured states.\n'
overview_query plow-runtime-breakdown 14 overview-command-zoom 63 436f6d6d616e6420657865637574696f6e |
  jq -e '.Path == ["Compound shell invocation","GitHub Actions operation","Git inspection","File inspection"]' > /dev/null
sql -c "INSERT INTO plow_read.rankings VALUES
  (41, 5, 'Rust test', 1500000, 1, 1),
  (41, 6, 'Rust build', 1200000, 1, 1),
  (41, 7, 'JavaScript test', 600000, 1, 1);
  INSERT INTO plow_read.overview_operations VALUES
  (63, 'CI', 'verify · Job failed', 600000, 1),
  (63, 'Tool activity', 'Rust test', 700000, 1)" > /dev/null
overview_query plow-runtime-breakdown 14 overview-command-palette 63 436f6d6d616e6420657865637574696f6e |
  jq -e '[.Path, ._color] | transpose |
    any(.[]; . == ["Rust test", 2]) and any(.[]; . == ["Rust build", 3])
    and any(.[]; . == ["JavaScript test", 2])' > /dev/null
overview_query plow-runtime-breakdown 14 overview-ci-failure 63 4349 |
  jq -e '[.Path, ._color] | transpose | any(.[]; . == ["verify · Job failed", 1])' > /dev/null
sql -c "DELETE FROM plow_read.rankings WHERE snapshot_id = 41 AND rank BETWEEN 5 AND 7;
  DELETE FROM plow_read.overview_operations
  WHERE snapshot_id = 63 AND (category, operation) IN
  (('CI', 'verify · Job failed'), ('Tool activity', 'Rust test'))" > /dev/null

api "$origin/api/dashboards/uid/plow-thread-details" > "$job/plow-thread-details.json"
jq -e '{
  from:"now-2h",to:"now",
  queries:[.dashboard.templating.list[] | select(.name == "thread" and .type == "query" and .allowCustomValue) |
    {refId:"A",datasource,rawSql:.query,format:"table",rawQuery:true}]
} | select(.queries | length == 1)' "$job/plow-thread-details.json" > "$job/thread-picker-request.json"
api -H 'Content-Type: application/json' --data-binary @"$job/thread-picker-request.json" "$origin/api/ds/query" |
  jq -e '.results.A.frames[0] |
    .schema.fields[0].name == "__text" and .schema.fields[1].name == "__value"
    and (.data.values[0] | index("Fixture thread · fixture-a") != null and index("Fixture thread · fixture-b") != null)
    and (.data.values[1] | index("fixture-a") != null and index("fixture-b") != null and index("fixture-old") == null)' > /dev/null
