sql <<'SQL' > /dev/null
WITH points AS (
  SELECT jsonb_agg(jsonb_build_object(
    'mergedMs', 1796335200000 + n * 1000,
    'cohort', jsonb_build_object(
      'timeBefore', jsonb_build_object('count', 10, 'sum', n * 600000),
      'timeAfter', jsonb_build_object('count', 8, 'sum', n * 480000),
      'spendBefore', jsonb_build_object('count', 10, 'sum', n * 1000000000::bigint),
      'spendAfter', jsonb_build_object('count', CASE WHEN n = 503 THEN 0 ELSE 10 END, 'sum', 0)))
    ORDER BY n DESC) AS trend
  FROM generate_series(1,503) AS n
), cohorts AS (
  SELECT jsonb_build_object('repository','fixture/chart',
    'recent', jsonb_build_object(
      'timeBefore','{"sum":6600000,"count":10}'::jsonb,
      'timeAfter','{"sum":5280000,"count":8}'::jsonb,
      'spendBefore','{"sum":11000000000,"count":10}'::jsonb)) AS chart, points.trend
  FROM points
)
UPDATE plow_load.pr_cycle_time
SET delivery_cycle = delivery_cycle || jsonb_build_object('plant', jsonb_build_array(
  cohorts.chart || jsonb_build_object('preceding','50',
    'recent', cohorts.chart->'recent' || jsonb_build_object('phaseTrend', jsonb_path_query_array(cohorts.trend, '$[0 to 50]')),
    'prior', '{"timeBefore":{"sum":3300000,"count":10},"timeAfter":{"sum":10560000,"count":8},"spendBefore":{"sum":11000000000,"count":10}}'::jsonb),
  cohorts.chart || jsonb_build_object('preceding','100',
    'recent', cohorts.chart->'recent' || jsonb_build_object('phaseTrend', jsonb_path_query_array(cohorts.trend, '$[0 to 100]')),
    'prior', '{"timeBefore":{"sum":13200000,"count":10},"timeAfter":{"sum":5280000,"count":8},"spendBefore":{"sum":5500000000,"count":10}}'::jsonb),
  cohorts.chart || jsonb_build_object('preceding','all',
    'recent', cohorts.chart->'recent' || jsonb_build_object('phaseTrend', cohorts.trend),'prior','{}'::jsonb),
  cohorts.chart || jsonb_build_object('preceding','500', 'prior','{}'::jsonb,
    'recent', cohorts.chart->'recent' || jsonb_build_object('phaseTrend', jsonb_path_query_array(cohorts.trend, '$[0 to 500]'))),
  cohorts.chart || jsonb_build_object('repository','fixture/old-chart','preceding','50',
    'recent', cohorts.chart->'recent' || jsonb_build_object('phaseTrend', jsonb_path_query_array(cohorts.trend, '$[0 to 10]'))),
  cohorts.chart || jsonb_build_object('repository','fixture/old-chart','preceding','100'),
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

for selection in 50 100 500 all; do
  query_phase chart "$selection" > "$job/pr-phase-$selection.json"
done
for selection in 50 100 500 all; do
  case $selection in
    all) points=503 ;;
    *) points=$((selection+1)) ;;
  esac
  jq -e --argjson count "$points" --slurpfile base "$job/pr-phase-50.json" '
    .results as $r |
    all(range(60;64) | tostring; . as $id |
      $r["A"+$id] as $exact | $r["B"+$id] as $visual |
      $exact.frames[0].data.values as $data |
      $visual.frames[0].data.values as $display |
      $exact.status == 200 and $visual.status == 200
      and ($data[0] | length) == $count
      and $data[0] == [range(504-$count;504) | 1796335200000 + . * 1000]
      and $display[0][0] == 1796331600000 and $display[0][-1] == 1796335200000
      and $display[1] == $data[1]
      and $data[1][-51:] == $base[0].results["A"+$id].frames[0].data.values[1])
    and $r.A60.frames[0].data.values[1] == [range(504-$count;504)]
    and $r.A61.frames[0].data.values[1] == [range(504-$count;504)]
    and $r.A62.frames[0].data.values[1] == [range(504-$count;504) | . / 10]
    and $r.A63.frames[0].data.values[1] == ([range($count-1) | 0] + [null])
  ' "$job/pr-phase-$selection.json" > /dev/null
done
jq -e '[.results.B60,.results.B61,.results.B62,.results.B63] | map(.frames[0].schema.fields[1].name)
  == ["−50%","0%","+100%","Change unavailable"]' "$job/pr-phase-100.json" > /dev/null
query_phase old-chart 100 | jq -e 'all(.results[]; .status == 200 and (.frames[0].data.values[0] | length) == 11)' > /dev/null
query_phase legacy 50 | jq -e 'all(.results[]; .status == 200 and .frames[0].data.values == [])' > /dev/null
printf 'Grafana Viewer verified scoped rolling phase trends, legacy fallback, and zero and unknown coverage.\n'
