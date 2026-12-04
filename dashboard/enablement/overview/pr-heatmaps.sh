sql < load/postgres/migrations/pr-cycle-time/034-pr-phase-evidence.sql > /dev/null
sql <<'SQL' > /dev/null
WITH samples AS (
  SELECT jsonb_build_object(
    'repository', 'fixture/heatmaps', 'prNumber', n::text,
    'mergedMs', 1796335200000 - n / 2,
    'beforeOpenAdjustedMs', CASE WHEN n = 1 THEN NULL ELSE 0 END,
    'afterOpenAdjustedMs', CASE WHEN n = 1 THEN NULL ELSE n * 60000 END,
    'status', CASE WHEN n = 1 THEN 'missing-start' ELSE 'measured' END,
    'observedBeforeOpenUsdNano', CASE WHEN n = 1 THEN NULL ELSE 0 END,
    'observedAfterOpenUsdNano', CASE WHEN n = 1 THEN NULL ELSE n * 250000000::bigint END,
    'spendStatus', CASE WHEN n = 1 THEN 'missing-start' ELSE 'partial-usage' END) AS sample
  FROM generate_series(1, 62) AS n
  UNION ALL
  SELECT '{"repository":"fixture/heatmaps-single","prNumber":"91","mergedMs":1796335200000,
    "beforeOpenAdjustedMs":0,"afterOpenAdjustedMs":42000,"status":"measured","spendStatus":"missing-usage"}'
)
SELECT plow_load.publish_pr_cycle_time(jsonb_build_object(
  'cutoffMs', cutoff_ms + 1, 'partial', partial, 'days', days,
  'deliveryCycle', jsonb_build_object('samples', (SELECT jsonb_agg(sample) FROM samples))))
FROM plow_load.pr_cycle_time;
SQL

api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/pr-heatmaps-dashboard.json"
for scope in heatmaps heatmaps-single heatmaps-absent; do
  jq -e --arg repo "'fixture/$scope'" '
    {from:"now-1h",to:"now",queries:[.dashboard.panels[] |
      select(.type == "heatmap" and (.id == 56 or .id == 57)) |
      (.id | tostring) as $id | .targets[0] |
      .refId = $id | .rawSql |= (split("${repository:sqlstring}") | join($repo))]}
    | select(.queries | length == 2)' "$job/pr-heatmaps-dashboard.json" > "$job/pr-heatmaps-query.json"
  api --json @"$job/pr-heatmaps-query.json" "$origin/api/ds/query" > "$job/pr-$scope.json"
done
jq -e '
  def values($id): .results[$id] | select(.status == 200) | .frames[0].data.values;
  (values("56") as $time | values("57") as $spend |
    $time[0] == [range(1;61)] and $time[0] == $spend[0]
    and $time[3] == $spend[3] and $time[3][:4] == ["#1","#3","#2","#5"]
    and $time[1][:3] == [null,0,0] and $time[2][:3] == [null,180000,120000]
    and $spend[1][:3] == [null,0,0] and $spend[2][:3] == [null,0.75,0.5]
    and $spend[4][1] == "https://github.com/fixture/heatmaps/pull/3"
    and $spend[6][1] == "partial-usage")
' "$job/pr-heatmaps.json" > /dev/null
jq -e '.results["56"].frames[0].data.values[:4] == [[1,2],[0,null],[42000,null],["#91",null]]
  and .results["57"].frames[0].data.values == []' "$job/pr-heatmaps-single.json" > /dev/null
jq -e 'all(.results[]; .status == 200 and .frames[0].data.values == [])' "$job/pr-heatmaps-absent.json" > /dev/null
printf 'Grafana Viewer heatmaps verified merge order, phase values, and missing evidence.\n'
