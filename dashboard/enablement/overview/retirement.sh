api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/time-tokens.json"
jq -e '.meta.provisioned
  and .dashboard.time == {from:"now-24h",to:"now"}
  and ([.dashboard.panels[] | select(.timeFrom != null and .id != 13) | .timeFrom] | length > 0 and all(. == "24h"))
  and any(.dashboard.panels[]; .id == 50 and .title == "Plow or Plant" and .type == "gauge" and .gridPos.y == 3)
  and any(.dashboard.panels[]; .id == 11 and .title == "Delivery time coverage")
  and any(.dashboard.panels[]; .id == 32 and .title == "Token spend coverage")
  and all(.dashboard.panels[]; .id != 20 and .id != 24 and .id != 42 and .id != 43)
  and ([.dashboard.panels[] | select(.id == 53 or .id == 16) | .gridPos] as $findings
    | ($findings | map(.x)) == [0,12] and ($findings | map(.y) | unique | length) == 1)
  and any(.dashboard.panels[]; .id == 53 and .targets[0].panelId == 12)
  and any(.dashboard.panels[]; .id == 19 and .title == "PRs merged per hour")
  and (.dashboard.panels[] | select(.id == 13) |
  [.transformations[].id] == ["filterByValue","filterFieldsByName","partitionByValues"]
  and .transformations[0].options.type == "include"
  and (.transformations[0].options.filters | map([.fieldName,.config.id])) == [["time","isNotNull"]]
  and .transformations[1].options.include.names == ["time","timeend","Thread key","Thread","Classification"]
  and .transformations[2].options.fields == ["Thread key","Thread"]
  and .options.mergeValues == false
  and .fieldConfig.defaults.links[0].title == "Open thread waterfall")' "$job/time-tokens.json" > /dev/null
for uid in plow-overview plow-pr-cycle-time plow-runtime-ranking; do
  [[ $(api --no-fail "$origin/api/dashboards/uid/$uid" -o /dev/null -w '%{http_code}') == 404 ]]
done
docker cp dashboard/fixtures/archived-dashboards/. "$(compose ps -q grafana-etl):/opt/plow/etl-dashboards/"
compose restart grafana-etl
compose up -d --no-recreate --no-build --wait --wait-timeout 90 grafana-etl
endpoint=$(compose port grafana-etl 3000)
[[ $endpoint == 127.0.0.1:* ]]
origin="http://$endpoint"

for view in ranking invocations source; do
  api "$origin/api/dashboards/uid/plow-runtime-$view" > "$job/$view.json"
  jq -e '.meta.provisioned' "$job/$view.json" > /dev/null
done
for view in invocations source; do
  jq -e '.meta.folderTitle == "Drill-downs"' "$job/$view.json" > /dev/null
done
[[ $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "$origin/api/dashboards/uid/plow-runtime-ranking") == 401 ]]
