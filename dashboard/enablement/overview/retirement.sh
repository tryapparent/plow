api "$origin/api/dashboards/uid/plow-time-tokens" > "$job/time-tokens.json"
jq -e '.meta.provisioned and (.dashboard.panels[] | select(.id == 13) |
  .transformations[0].options.include.names == ["time","timeend","Thread key","Thread","Classification"]
  and .transformations[1].options.fields == ["Thread key","Thread"]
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
