sql < load/postgres/migrations/pr-cycle-time/034-pr-phase-evidence.sql > /dev/null
sql < load/postgres/migrations/pr-cycle-time/036-pr-observed-spend-total.sql > /dev/null
sql < load/postgres/migrations/pr-cycle-time/037-repository-plant-cohorts.sql > /dev/null
sql < load/postgres/migrations/pr-cycle-time/038-pr-sequential-spend-estimate.sql > /dev/null
sql <<'SQL' > /dev/null
WITH samples AS (
  SELECT jsonb_build_object(
    'repository', 'fixture/chart', 'prNumber', n::text,
    'mergedMs', 1796335200000 - n / 2,
    'beforeOpenAdjustedMs', CASE WHEN n IN (1, 3, 512) THEN NULL WHEN n = 2 THEN 0 ELSE 60000 END,
    'afterOpenAdjustedMs', CASE WHEN n = 2 THEN 0 ELSE n * 60000 END,
    'adjustedElapsedMs', CASE WHEN n = 2 THEN 0 ELSE (n + 1) * 60000 END,
    'status', 'measured',
    'observedBeforeOpenUsdNano', CASE WHEN n IN (1, 4, 511) THEN NULL ELSE 0 END,
    'observedAfterOpenUsdNano', CASE WHEN n = 4 THEN NULL WHEN n = 2 THEN 0 ELSE n * 250000000::bigint END,
    'observedTotalUsdNano', CASE WHEN n IN (1, 4, 5, 511) THEN NULL WHEN n = 2 THEN 0 ELSE n * 250000000::bigint END,
    'sequentialSpendUsdNano', CASE WHEN n = 4 THEN 625000000 END,
    'sequentialSpendCoverage', CASE WHEN n = 4 THEN 'partial-sequential-estimate' END,
    'estimatedUsdNano', CASE WHEN n = 5 THEN n * 250000000::bigint END,
    'spendStatus', CASE n WHEN 4 THEN 'ambiguous' WHEN 5 THEN 'measured' ELSE 'partial-usage' END) AS sample
  FROM generate_series(1, 512) AS n
  UNION ALL
  SELECT '{"repository":"fixture/chart-single","prNumber":"91","mergedMs":1796335200000,
    "beforeOpenAdjustedMs":20000,"afterOpenAdjustedMs":22000,"adjustedElapsedMs":42000,
    "status":"measured","spendStatus":"missing-usage"}'
)
SELECT plow_load.publish_pr_cycle_time(jsonb_build_object(
  'cutoffMs', cutoff_ms + 1, 'partial', partial, 'days', days,
  'deliveryCycle', jsonb_build_object(
    'samples', (SELECT jsonb_agg(sample) FROM samples),
    'plant', '[{"repository":"fixture/chart","preceding":"50","plantBps":5800,"qualityBps":9200}]'::jsonb)))
FROM plow_load.pr_cycle_time;
SQL

api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/pr-chart-dashboard.json"
jq -e '.dashboard.templating.list[] | select(.name == "preceding")
  | .current.value == "50" and [.options[].value] == ["50","100","500","all"]' \
  "$job/pr-chart-dashboard.json" > /dev/null
jq -e '.dashboard.panels as $panels
  | ($panels[] | select(.id == 50) | .gridPos) as $gauge
  | ($panels[] | select(.id == 56 and .type == "xychart") | .gridPos) as $chart
  | $chart.x == ($gauge.x + $gauge.w) and $chart.y == $gauge.y and $chart.h == $gauge.h
    and all($panels[]; .id != 57)' "$job/pr-chart-dashboard.json" > /dev/null
query_chart() {
  local scope=$1 preceding=$2
  jq -e --arg repo "'fixture/$scope'" --arg preceding "'$preceding'" '
    {from:"now-1h",to:"now",queries:[.dashboard.panels[] |
      select(.id == 56) | .targets[] |
      .rawSql |= (split("${repository:sqlstring}") | join($repo)
        | split("${preceding:sqlstring}") | join($preceding))]}
    | select(.queries | length == 2)' "$job/pr-chart-dashboard.json" > "$job/pr-chart-query.json"
  api --json @"$job/pr-chart-query.json" "$origin/api/ds/query"
}

for size in 50 100 500 all; do
  first_time=1
  first_spend=1
  case $size in
    all) length=512; first_time=2 ;;
    500) length=510; first_spend=2 ;;
    *) length=$((10+size)) ;;
  esac
  query_chart chart "$size" > "$job/pr-chart-$size.json"
  jq -e --argjson length "$length" --argjson first_time "$first_time" --argjson first_spend "$first_spend" '
    def values($id): .results[$id] | select(.status == 200) | .frames[0].data.values;
    (values("A") as $time | values("B") as $spend |
      $time[0] == [range($first_time; $length+1)] and $spend[0] == [range($first_spend; $length+1)]
      and $time[2][($first_spend-1):] == $spend[2][($first_time-1):]
      and $time[2][-5:] == ["#4","#5","#2","#3","#1"]
      and $time[1][-5:] == [300000,360000,0,0,0]
      and $time[7][-5:] == [null,null,null,"#2","#2"]
      and $spend[1][-5:] == [0.625,1.25,0,0.75,0.75]
      and $spend[7][-5:] == [null,null,null,null,"#3"]
      and $spend[3][-1] == "https://github.com/fixture/chart/pull/1"
      and $spend[5][-5:] == ["partial-sequential-estimate","measured","partial-usage","partial-usage","partial-usage"]
      and (if $first_time == 2 then $spend[7][2] == "#510" else true end))
  ' "$job/pr-chart-$size.json" > /dev/null
done
query_chart chart-single 50 > "$job/pr-chart-single.json"
jq -e '.results.A.frames[0].data.values[:3] == [[1],[42000],["#91"]]
  and .results.B.frames[0].data.values == []' "$job/pr-chart-single.json" > /dev/null
query_chart chart-absent 50 > "$job/pr-chart-absent.json"
jq -e 'all(.results[]; .status == 200 and .frames[0].data.values == [])' "$job/pr-chart-absent.json" > /dev/null
printf 'Grafana Viewer chart verified cohort changes, chronological carry-forward, zero and missing evidence.\n'
