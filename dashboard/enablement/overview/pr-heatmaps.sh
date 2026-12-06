for migration in 034-pr-phase-evidence 036-pr-observed-spend-total 038-pr-sequential-spend-estimate; do
  sql < "load/postgres/migrations/pr-cycle-time/$migration.sql" > /dev/null
done

sql <<'SQL' > /dev/null
WITH samples AS (
  SELECT jsonb_build_object(
    'repository', 'fixture/heatmaps', 'prNumber', n::text,
    'mergedMs', 1796335200000 - n / 2,
    'beforeOpenAdjustedMs', CASE WHEN n = 1 THEN NULL WHEN n = 2 THEN 0 ELSE 60000 END,
    'afterOpenAdjustedMs', CASE WHEN n = 2 THEN 0 ELSE n * 60000 END,
    'adjustedElapsedMs', CASE WHEN n = 2 THEN 0 ELSE (n + 1) * 60000 END,
    'status', 'measured',
    'observedBeforeOpenUsdNano', CASE WHEN n IN (1, 4) THEN NULL ELSE 0 END,
    'observedAfterOpenUsdNano', CASE WHEN n = 4 THEN NULL WHEN n = 2 THEN 0 ELSE n * 250000000::bigint END,
    'observedTotalUsdNano', CASE WHEN n IN (1, 4, 5) THEN NULL WHEN n = 2 THEN 0 ELSE n * 250000000::bigint END,
    'sequentialSpendUsdNano', CASE WHEN n = 4 THEN 625000000 END,
    'sequentialSpendCoverage', CASE WHEN n = 4 THEN 'partial-sequential-estimate' END,
    'estimatedUsdNano', CASE WHEN n = 5 THEN n * 250000000::bigint END,
    'spendStatus', CASE n WHEN 4 THEN 'ambiguous' WHEN 5 THEN 'measured' ELSE 'partial-usage' END) AS sample
  FROM generate_series(1, 512) AS n
  UNION ALL
  SELECT '{"repository":"fixture/heatmaps-single","prNumber":"91","mergedMs":1796335200000,
    "beforeOpenAdjustedMs":20000,"afterOpenAdjustedMs":22000,"adjustedElapsedMs":42000,
    "status":"measured","spendStatus":"missing-usage"}'
)
SELECT plow_load.publish_pr_cycle_time(jsonb_build_object(
  'cutoffMs', cutoff_ms + 1, 'partial', partial, 'days', days,
  'deliveryCycle', jsonb_build_object('samples', (SELECT jsonb_agg(sample) FROM samples))))
FROM plow_load.pr_cycle_time;
SQL

api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/pr-heatmaps-dashboard.json"
jq -e '.dashboard.templating.list[] | select(.name == "preceding")
  | .current.value == "50" and [.options[].value] == ["50","100","500","all"]' \
  "$job/pr-heatmaps-dashboard.json" > /dev/null
jq -e '.dashboard.panels as $panels
  | ($panels[] | select(.id == 16) | .gridPos) as $timeRanking
  | ($panels[] | select(.id == 44) | .gridPos) as $spendRanking
  | ($panels[] | select(.id == 58 and .type == "heatmap") | .gridPos) as $time
  | ($panels[] | select(.id == 57 and .type == "heatmap") | .gridPos) as $spend
  | ($panels[] | select(.id == 55) | .gridPos.y) as $evidenceStart
  | $time.y == ($timeRanking.y + $timeRanking.h)
    and $spend.y == ($spendRanking.y + $spendRanking.h) and $time.y == $spend.y
    and ($time.y + $time.h) == $evidenceStart
    and $time.h == $spend.h and $time.w == $spend.w
    and [$time.x, $time.w] == [$timeRanking.x, $timeRanking.w]
    and [$spend.x, $spend.w] == [$spendRanking.x, $spendRanking.w]
    and ($time.x + $time.w) == $spend.x
' "$job/pr-heatmaps-dashboard.json" > /dev/null
query_heatmaps() {
  local scope=$1 preceding=$2
  jq -e --arg repo "'fixture/$scope'" --arg preceding "'$preceding'" '
    {from:"now-1h",to:"now",queries:[.dashboard.panels[] |
      select(.type == "heatmap" and (.id == 58 or .id == 57)) |
      (.id | tostring) as $id | .targets[0] |
      .refId = $id | .rawSql |= (split("${repository:sqlstring}") | join($repo)
        | split("${preceding:sqlstring}") | join($preceding))]}
    | select(.queries | length == 2)' "$job/pr-heatmaps-dashboard.json" > "$job/pr-heatmaps-query.json"
  api --json @"$job/pr-heatmaps-query.json" "$origin/api/ds/query"
}
for scope in heatmaps heatmaps-single heatmaps-absent; do
  query_heatmaps "$scope" 50 > "$job/pr-$scope.json"
done
for size in 100 500 all; do
  case $size in
    all) length=512 ;;
    *) length=$((10+size)) ;;
  esac
  query_heatmaps heatmaps "$size" | jq -e --argjson length "$length" '
    all(.results[]; .status == 200 and .frames[0].data.values[0] == [range(1; $length+1)])
    and (.results["58"].frames[0].data.values[2] == .results["57"].frames[0].data.values[2])
    and all(.results[]; .frames[0].data.values as $values
      | $values[2][0] == "#1"
        and $values[2][-1] == ("#" + ([512, $length + 1] | min | tostring))
        and $values[3] == [$values[2][] | sub("^#";"https://github.com/fixture/heatmaps/pull/")])
  ' > /dev/null
done
jq -e '
  def values($id): .results[$id] | select(.status == 200) | .frames[0].data.values;
  (values("58") as $time | values("57") as $spend |
    $time[0] == [range(1;61)] and $time[0] == $spend[0]
    and $time[2] == $spend[2] and $time[2][:5] == ["#1","#3","#2","#5","#4"] and $time[2][-1] == "#61"
    and $time[1][:4] == [null,240000,0,360000]
    and $spend[1][:5] == [null,0.75,0,1.25,0.625]
    and $spend[3][1] == "https://github.com/fixture/heatmaps/pull/3"
    and $spend[5][:5] == ["partial-usage","partial-usage","partial-usage","measured","partial-sequential-estimate"])
' "$job/pr-heatmaps.json" > /dev/null
jq -e '.results["58"].frames[0].data.values[:3] == [[1,2],[42000,null],["#91",null]]
  and .results["57"].frames[0].data.values == []' "$job/pr-heatmaps-single.json" > /dev/null
jq -e 'all(.results[]; .status == 200 and .frames[0].data.values == [])' "$job/pr-heatmaps-absent.json" > /dev/null
printf 'Grafana Viewer heatmaps verified merge order, phase values, and missing evidence.\n'
