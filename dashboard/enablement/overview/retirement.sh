api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/time-tokens.json"
jq -e '.meta.provisioned
  and .dashboard.time == {from:"now-24h",to:"now"}
  and all(.dashboard.panels[]; .timeFrom == null)
  and any(.dashboard.panels[]; .id == 50 and .title == "Plant score · 50% neutral" and .type == "gauge" and .gridPos.y == 3)
  and all(.dashboard.panels[]; .id | IN(11,13,20,24,32,42,43,53) | not)
  and all(.dashboard.panels[] | select(.id == 12 or .id == 31);
    .type == "marcusolsson-treemap-panel" and [.targets[].refId] == ["A","B"])
  and ([.dashboard.panels[] | select(.id == 64 or .id == 65)
    | select(.type == "marcusolsson-dynamictext-panel"
      and .datasource.uid == "-- Dashboard --"
      and (.options.afterRender | contains("renderOperationInspector")))
    | [.id, .targets[0].panelId]] == [[64,12],[65,31]])
  and (.dashboard.panels |
    ([.[] | select(.id == 57 or .id == 58) | .gridPos | .y + .h] | max) as $heatmapsEnd |
    ([.[] | select(.id == 55) | .gridPos.y] | first) as $evidenceStart |
    [.[] | select(.id == 16 or .id == 44)] |
    length == 2 and all(.[]; [.targets[].refId] == ["A"]
      and .gridPos.y == $heatmapsEnd and (.gridPos.y + .gridPos.h) == $evidenceStart))
  and any(.dashboard.panels[]; .id == 19 and .title == "Time between merged PRs")' "$job/time-tokens.json" > /dev/null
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
