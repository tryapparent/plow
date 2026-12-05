sql <<'SQL' > /dev/null
WITH points AS (
  SELECT jsonb_agg(jsonb_build_object(
    'mergedMs', 1796335200000 + n * 1000,
    'cohort', jsonb_build_object(
      'timeBefore', jsonb_build_object('count', 10, 'sum', n * 600000),
      'timeAfter', jsonb_build_object('count', 8, 'sum', n * 480000),
      'spendBefore', jsonb_build_object('count', 10, 'sum', n * 1000000000::bigint),
      'spendAfter', jsonb_build_object('count', CASE WHEN n = 11 THEN 0 ELSE 10 END, 'sum', 0)))
    ORDER BY n DESC) AS trend
  FROM generate_series(1,11) AS n
), cohorts AS (
  SELECT jsonb_build_object('repository','fixture/chart',
    'recent', jsonb_build_object('phaseTrend', points.trend,
      'timeBefore','{"sum":6600000,"count":10}'::jsonb,
      'timeAfter','{"sum":5280000,"count":8}'::jsonb,
      'spendBefore','{"sum":11000000000,"count":10}'::jsonb)) AS chart
  FROM points
)
UPDATE plow_load.pr_cycle_time
SET delivery_cycle = delivery_cycle || jsonb_build_object('plant', jsonb_build_array(
  cohorts.chart || jsonb_build_object('preceding','50',
    'prior', '{"timeBefore":{"sum":3300000,"count":10},"timeAfter":{"sum":10560000,"count":8},"spendBefore":{"sum":11000000000,"count":10}}'::jsonb),
  cohorts.chart || jsonb_build_object('preceding','100',
    'prior', '{"timeBefore":{"sum":13200000,"count":10},"timeAfter":{"sum":5280000,"count":8},"spendBefore":{"sum":5500000000,"count":10}}'::jsonb),
  cohorts.chart || jsonb_build_object('preceding','all','prior','{}'::jsonb),
  jsonb_build_object('repository','fixture/legacy','preceding','50','recent','{}'::jsonb)))
FROM cohorts;
SQL

api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/pr-phase-dashboard.json"
jq -e '.dashboard.panels as $panels
  | ($panels[] | select(.id == 50) | .gridPos) as $gauge
  | [$panels[] | select(.id | IN(60,61,62,63))] as $stats
  | ($stats | length) == 4
    and all($stats[]; .type == "stat" and .options.graphMode == "area"
      and (.options.wideLayout or .options.showPercentChange | not))
    and [$stats[].gridPos | [.x,.y,.w,.h]] == [[8,3,8,4],[16,3,8,4],[8,7,8,4],[16,7,8,4]]
    and $stats[0].gridPos.x == ($gauge.x + $gauge.w)
    and all($panels[]; .type != "xychart" and .id != 13)' "$job/pr-phase-dashboard.json" > /dev/null

query_phase() {
  jq -e --arg repo "'fixture/$1'" --arg preceding "'$2'" '
    {from:"now-1h",to:"now",queries:[.dashboard.panels[] | .id as $panel |
      select(.type == "stat" and (.id | IN(60,61,62,63))) | .targets[] |
      .refId += ($panel | tostring) |
      .rawSql |= (split("${repository:sqlstring}") | join($repo)
        | split("${preceding:sqlstring}") | join($preceding)
        | split("${__from}") | join("1796331600000")
        | split("${__to}") | join("1796335200000"))]}
  ' "$job/pr-phase-dashboard.json" > "$job/pr-phase-query.json"
  api --json @"$job/pr-phase-query.json" "$origin/api/ds/query"
}

query_phase chart 50 > "$job/pr-phase-frames.json"
jq -e '.results |
  all(.[]; .status == 200 and (.frames[0].data.values[0] | length) == 11)
  and ([.A60,.A61,.A62,.A63] | map(.frames[0].schema.fields[1].name))
    == ["+100%","−50%","0%","Change unavailable"]
  and .A60.frames[0].data.values[0] == [range(1;12) | 1796335200000 + . * 1000]
  and .A60.frames[0].data.values[1] == [range(1;12)]
  and .A61.frames[0].data.values[1] == [range(1;12)]
  and .A62.frames[0].data.values[1] == [range(1;12) | . / 10]
  and .A63.frames[0].data.values[1] == ([range(0;10) | 0] + [null])
' "$job/pr-phase-frames.json" > /dev/null
jq -e '.results as $r |
  all(range(60;64) | tostring; . as $id |
    ($r["B"+$id].frames[0].data.values) as $visual |
    $visual[0] == [range(11) | 1796331600000 + . * 360000]
    and $visual[1] == $r["A"+$id].frames[0].data.values[1])
' "$job/pr-phase-frames.json" > /dev/null
query_phase chart 100 > "$job/pr-phase-100-frames.json"
query_phase chart all > "$job/pr-phase-all-frames.json"
jq -e --slurpfile base "$job/pr-phase-frames.json" --slurpfile all "$job/pr-phase-all-frames.json" '
  .results as $comparison |
  ([.results.B60,.results.B61,.results.B62,.results.B63] | map(.frames[0].schema.fields[1].name))
    == ["−50%","0%","+100%","Change unavailable"]
  and all($base[0].results | keys[]; . as $id |
    $comparison[$id].status == 200
    and $comparison[$id].frames[0].data.values == $base[0].results[$id].frames[0].data.values
    and $all[0].results[$id].status == 200
    and $all[0].results[$id].frames[0].data.values == $base[0].results[$id].frames[0].data.values
    and $all[0].results[$id].frames[0].schema.fields[1].name == "Change unavailable")
' "$job/pr-phase-100-frames.json" > /dev/null
query_phase legacy 50 | jq -e 'all(.results[]; .status == 200 and .frames[0].data.values == [])' > /dev/null
printf 'Grafana Viewer verified four aligned phase stats, chronological series, zero and unknown coverage.\n'
