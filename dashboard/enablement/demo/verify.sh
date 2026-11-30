set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")"
if [[ ${1:-} == --push ]]; then
  exec docker compose config -q
fi

job=$(mktemp -d /tmp/apparent-dev-plow-vision-proof-XXXXXX)
suffix=${job##*-}
project=plow-vision-proof-${suffix,,}
export PLOW_DEMO_PORT=0
compose() { docker compose -p "$project" "$@"; }
cleanup() {
  local status=$?
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
    printf 'Demo verification evidence: %s\n' "$job"
  fi
  compose down > "$job/cleanup.log" 2>&1 || true
  if (( status == 0 )); then rm -r -- "$job"; fi
}
trap cleanup EXIT

compose up -d --wait --wait-timeout 120
endpoint=$(compose port grafana 3000)
[[ $endpoint == 127.0.0.1:* ]]
origin="http://$endpoint"
api() { curl -fsS --max-time 10 "$@"; }
query() {
  jq -c --argjson id "$2" '
    {from:"now-24h",to:"now",queries:[.dashboard.panels[] | select(.id == $id) | .targets[]]}
  ' "$job/$1.json" |
    api -H 'Content-Type: application/json' --data-binary @- "$origin/api/ds/query" |
    jq -ce '.results.A | select(.status == 200) | .frames[0].data.values'
}

for dashboard in demo bottlenecks thread compare evidence; do
  api "$origin/api/dashboards/uid/plow-vision-$dashboard" > "$job/$dashboard.json"
  jq -e '.meta.provisioned and .dashboard.editable == false
    and any(.dashboard.tags[]; . == "Synthetic demo")' "$job/$dashboard.json" > /dev/null
done
api "$origin/api/datasources" | jq -e '
  length == 1 and .[0].uid == "plow-demo-fixtures" and .[0].type == "grafana-testdata-datasource" and .[0].readOnly
' > /dev/null
[[ $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "$origin/api/org/users") == 403 ]]
jq -e '.dashboard.panels | map([.id,.gridPos.x,.gridPos.y]) ==
  [[10,0,0],[11,0,4],[12,8,4],[16,0,14],[15,0,21],[13,13,21]]' "$job/demo.json" > /dev/null
query demo 11 | jq -e '(.[0] | length) == 8 and .[1] == [0.16,0.18,0.20,0.22,0.24,0.26,0.28,0.30]' > /dev/null
query demo 12 | jq -e '.[0][:2] == ["CI queue","Model call"] and .[2][1] == 30' > /dev/null
query demo 15 | jq -e '(.[0] | length) == 7 and (.[3] | max) == 39' > /dev/null
jq -e '.dashboard.time == {from:"now-7d/d",to:"now-1d/d"} and
  any(.dashboard.panels[]; .id == 13 and .timeFrom == "0d/d" and .timeShift == "1d/d")' "$job/demo.json" > /dev/null
query demo 13 | jq -e '.[1][2] == "ci_queue" and .[3][3] == "human_wait"' > /dev/null
query bottlenecks 2 | jq -e '[.[0], .[1]] | transpose | map(select(.[0]=="Commands")|.[1]) ==
  ["Rust test","Rust build","Git inspection","File inspection","JavaScript test","Git fetch"]' > /dev/null
query bottlenecks 2 | jq -e '
  [.[0], .[2]] | transpose | group_by(.[0]) | map([.[0][0],(map(.[1])|add)]) |
  . == [["CI execution",540],["CI queue",1200],["Commands",360],["Model call",900]]' > /dev/null
diff <(query demo 16) <(query bottlenecks 3)
query bottlenecks 3 | jq -e '
  .[0][0] == "Publication failed" and .[1][0] == 3 and .[2][0] == 2 and .[4][0] == "Unknown"' > /dev/null
jq -e '.dashboard.panels[] | select(.type == "traces") | .targets[0].rawFrameContent | fromjson |
  .[0].fields | any(.name == "operationName" and .values[6] == "Publish installer · HTTP 500") and
    any(.name == "startTime" and all(.values[]; type == "number"))' "$job/thread.json" > /dev/null
query compare 2 | jq -e '.[1:] == [[25,25],[95,15],[40,40],[32,32]]' > /dev/null
query compare 4 | jq -e '.[2] == ["12:10","10:50","10:50"]
  and .[3] == ["12:12","10:52","Unknown"] and .[4] == [192,112,null]' > /dev/null
query evidence 2 > "$job/receipts.json"
jq -e '
  [.[0], .[2], .[3], .[4]] | transpose | .[2:] == [
    ["CI job queued","09:25","09:25","09:25"],
    ["CI runner started","11:00","09:40","09:40"],
    ["PR merged","11:40","10:20","10:20"],
    ["Landed CI passed","12:04","10:44","10:44"],
    ["Release published","12:10","10:50","10:50"],
    ["Access verified","12:12","10:52","Unknown"]
  ]' "$job/receipts.json" > /dev/null

compose up -d --no-build --wait --wait-timeout 90
[[ $(compose port grafana 3000) == "$endpoint" ]]
api "$origin/api/search" | jq -e 'map(.uid)|sort == ["plow-vision-bottlenecks","plow-vision-compare","plow-vision-demo","plow-vision-evidence","plow-vision-thread"]' > /dev/null
query evidence 2 | diff - "$job/receipts.json"
printf 'Synthetic Grafana demo verified Overview, Bottlenecks, waterfall input, Viewer access and Compose reapply.\n'
