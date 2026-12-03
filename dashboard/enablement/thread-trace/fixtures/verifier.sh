jq -n --arg id "$id" '{from:"0",to:"0",queries:[{
  refId:"A",queryType:"traceId",query:$id,datasource:{type:"tempo",uid:"plow-tempo"}}]}' > "$job/grafana-query.json"
api --json @"$job/grafana-query.json" "$origin/api/ds/query" > "$job/grafana-tempo.json"
jq -e '.results.A.status == 200 and (.results.A.frames | length > 0)' "$job/grafana-tempo.json" > /dev/null
compose up -d --wait --wait-timeout 60 loki
loki=$(compose port loki 3100)
[[ $loki == 127.0.0.1:* ]]
curl -fs --retry 30 --retry-delay 1 --max-time 2 "http://$loki/ready" > /dev/null
verifier_start=$((start-520000))
node "$trace_checks/fixtures/verifier.mjs" "$verifier_start" > "$job/verifier-evidence.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' \
  --json @"$job/verifier-evidence.json" "http://$loki/loki/api/v1/push"
jq --argjson cutoff "$((coverage_cutoff+1))" '.cutoffMs=$cutoff' "$job/roll.json" > "$job/verifier-roll.json"
for publication in verifier-published verifier-republished; do
  curl -fsS --max-time 80 --json @"$job/verifier-roll.json" \
    "http://$restate/PlowThreadTraces/roll" > "$job/$publication.json"
done
diff -u "$job/verifier-published.json" "$job/verifier-republished.json"
jq --arg from "$verifier_start" '.from=$from | .queries[0].threadId = "fixture:verifier"' \
  "$job/lookup.json" > "$job/verifier-lookup.json"
api --json @"$job/verifier-lookup.json" "$origin/api/ds/query" > "$job/verifier-lookup-result.json"
verifier_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/verifier-lookup-result.json")
jq --arg id "$verifier_id" '.queries[0].query = $id' "$job/grafana-query.json" > "$job/verifier-query.json"
api --json @"$job/verifier-query.json" "$origin/api/ds/query" > "$job/verifier-result.json"
jq -e --argjson start "$verifier_start" '
  [.results.A.frames[0].data.values | transpose[]] as $spans |
  def attribute($key): first(.[16][]? | select(.key == $key) | .value) // null;
  def row($evidence): [$spans[] | select(attribute("plow.evidence.id") == $evidence)];
  row("grafana-verifier") as $verified | row("legacy-verifier") as $old |
  row("wrapped-grafana-verifier") as $wrapped |
  ($verified | length == 1) and ($old | length == 1) and ($wrapped | length == 1)
  and ($verified[0] | .[3] == "Grafana integration" and .[12] == $start + 35000 and .[13] == 426000
    and attribute("plow.command.classification") == "Grafana integration"
    and attribute("plow.tool.input") == "bash platform/enablement/grafana.sh"
    and attribute("plow.tool.name") == "bash" and attribute("plow.timing.method") == "github_step_clock"
    and attribute("plow.source.url") == "https://github.com/tryapparent/plow/actions/runs/94/job/733#step:4:1")
  and ($old[0] | .[3] == "Run bash" and .[12] == $start + 462000 and .[13] == 2000
    and attribute("plow.tool.input") == "bash" and attribute("plow.command.classification") == null)
  and ($wrapped[0] | .[3] == "Grafana integration (action)" and .[12] == $start + 465000 and .[13] == 23000
    and attribute("plow.command.classification") == "Grafana integration"
    and attribute("plow.tool.input") == "bash platform/enablement/grafana.sh"
    and attribute("plow.timing.method") == "github_step_clock"
    and attribute("plow.source.url") == "https://github.com/tryapparent/plow/actions/runs/94/job/733#step:6:1")
  and all($spans[]; .[2] != $verified[0][1] and .[2] != $wrapped[0][1])
' "$job/verifier-result.json" > /dev/null
