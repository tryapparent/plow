api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/time-tokens.json"
jq -e '.meta.provisioned
  and .dashboard.time == {from:"now-24h",to:"now"}
  and all(.dashboard.panels[]; .timeFrom == null or .id == 13)
  and any(.dashboard.panels[]; .id == 50 and .title == "Plow or Plant" and .type == "gauge" and .gridPos.y == 3)
  and all(.dashboard.panels[]; .id | IN(11,20,24,32,42,43) | not)
  and ((.dashboard.panels[] | select(.id == 12) | .gridPos | .y + .h) as $operationEnd
    | [.dashboard.panels[] | select(.id == 53 or .id == 16) | [.gridPos.x, .gridPos.y]]
      == [[0,$operationEnd],[12,$operationEnd]])
  and any(.dashboard.panels[]; .id == 53 and .targets[0].panelId == 12)
  and any(.dashboard.panels[]; .id == 19 and .title == "Time between merged PRs")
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
