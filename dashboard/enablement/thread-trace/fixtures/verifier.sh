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
compose restart plow-etl
jq --argjson cutoff "$((coverage_cutoff+1))" '.cutoffMs=$cutoff' "$job/roll.json" > "$job/verifier-roll.json"
for publication in verifier-published verifier-republished; do
  curl -fsS --max-time 80 --json @"$job/verifier-roll.json" \
    "http://$restate/PlowThreadTraces/roll" > "$job/$publication.json"
done
diff -u "$job/verifier-published.json" "$job/verifier-republished.json"
[[ $(db "SELECT span.evidence_id, credit.investigation, credit.end_ms-credit.start_ms, credit.estimated
        FROM plow_read.span_operation_time credit JOIN plow_read.thread_trace_spans span
          ON (span.thread_key,span.id) = (credit.thread_key,credit.span_id)
        WHERE credit.thread_key = 'fixture:verifier' AND span.evidence_id IN ('ci-compound-commands','ci-failed-commands')
        ORDER BY credit.start_ms") == $'ci-compound-commands|npm ci|2000|t\nci-compound-commands|cat|1000|t\nci-compound-commands|head|1000|t\nci-failed-commands|Failed build and inspect|4000|f' ]]
jq --arg from "$verifier_start" '.from=$from | .queries[0].threadId = "fixture:verifier"' \
  "$job/lookup.json" > "$job/verifier-lookup.json"
api --json @"$job/verifier-lookup.json" "$origin/api/ds/query" > "$job/verifier-lookup-result.json"
verifier_id=$(jq -er '.results.A.frames[0].data.values[0][0] | select(test("^[a-f0-9]{32}$"))' "$job/verifier-lookup-result.json")
jq --arg id "$verifier_id" '.queries[0].query = $id' "$job/grafana-query.json" > "$job/verifier-query.json"
api --json @"$job/verifier-query.json" "$origin/api/ds/query" > "$job/verifier-result.json"
wrapped_receipt_id=$(jq -er 'first(.streams[].values[] | .[1] | fromjson | select(.stepNumber == 6) | .eventId)' "$job/verifier-evidence.json")
jq -e --argjson start "$verifier_start" --arg wrapped_id "$wrapped_receipt_id" '
  [.results.A.frames[0].data.values | transpose[]] as $spans |
  def attribute($key): first(.[16][]? | select(.key == $key) | .value) // null;
  def row($evidence): [$spans[] | select(attribute("plow.evidence.id") == $evidence)];
  row("grafana-verifier") as $verified | row("legacy-verifier") as $old |
  row($wrapped_id) as $wrapped |
  row("local-grafana-0") as $local | row("local-grafana-1") as $compound |
  ($verified | length == 1) and ($old | length == 1) and ($wrapped | length == 1)
  and ($verified[0] | .[3] == "Grafana integration" and .[12] == $start + 35000 and .[13] == 426000
    and attribute("plow.command.classification") == "Grafana integration"
    and attribute("plow.tool.input") == "bash platform/enablement/grafana.sh"
    and attribute("plow.tool.name") == "bash" and attribute("plow.timing.method") == "github_step_clock"
    and attribute("plow.source.url") == "https://github.com/tryapparent/plow/actions/runs/94/job/733#step:4:1")
  and ($old[0] | .[3] == "Run bash" and .[12] == $start + 462000 and .[13] == 2000
    and attribute("plow.tool.input") == "bash" and attribute("plow.command.classification") == null
    and attribute("plow.evidence.query") == null)
  and ($wrapped[0] | .[3] == "Grafana integration (action)" and .[12] == $start + 465000 and .[13] == 23000
    and attribute("plow.command.classification") == "Grafana integration"
    and attribute("plow.tool.input") == "bash platform/enablement/grafana.sh"
    and attribute("plow.timing.method") == "github_step_clock"
    and attribute("plow.source.url") == "https://github.com/tryapparent/plow/actions/runs/94/job/733#step:6:1")
  and ($local | length == 1) and ($compound | length == 1)
  and ($local[0] | .[3] == "bash platform/enablement/grafana.sh" and .[12] == $start + 2000 and .[13] == 4000
    and attribute("plow.command.classification") == ($wrapped[0] | attribute("plow.command.classification"))
    and attribute("plow.tool.input") == "time bash platform/enablement/grafana.sh")
  and ($compound[0] | attribute("plow.command.classification") == null)
  and all($spans[]; .[2] != $verified[0][1] and .[2] != $wrapped[0][1])
' "$job/verifier-result.json" > /dev/null

jq --arg wrapped_id "$wrapped_receipt_id" '
  first(.streams[] | select(.stream.plow_source=="github_history") | .values[]
    | select((.[1] | fromjson).eventId == $wrapped_id)) as [$at, $line]
  | ($line | fromjson) as $row
  | {streams:[
    {stream:{plow_source:"github_history",fixture_variant:"verifier-duplicate"},
     values:[[$at, ($row + {privatePayload:"UNPROJECTED_VERIFIER_VALUE"} | tojson)]]},
    {stream:{plow_source:"github_history",fixture_variant:"verifier-decoys"},
     values:[
       ([($row | .kind="other_kind"), ($row | .repository="other/plow"),
       ($row | .runId="93"), ($row | .attempt="2"), ($row | .headSha=("b" * 40)),
       ($row | .jobId="734"), ($row | .stepNumber=9), ($row | .eventId="other-verifier"),
       ($row | .startedMs += 1), ($row | .completedMs -= 1),
       ($row | .toolInput="UNPROJECTED_VERIFIER_COMMAND")][] | [$at, tojson]),
       [($at | rtrimstr("000000") | . + "000001"), $line]
     ]}
  ]}
' "$job/verifier-evidence.json" > "$job/verifier-decoys.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' \
  --json @"$job/verifier-decoys.json" "http://$loki/loki/api/v1/push"

for receipt in grafana-verifier wrapped-grafana-verifier platform-verifier; do
  receipt_id=$receipt
  if [[ $receipt == wrapped-grafana-verifier ]]; then receipt_id=$wrapped_receipt_id; fi
  jq -er --arg receipt "$receipt_id" '
    [.results.A.frames[0].data.values | transpose[]
      | .[16] | select(any(.[]?; .key == "plow.evidence.id" and .value == $receipt))
      | .[] | select(.key == "plow.evidence.query") | .value | fromjson]
    | select(length == 1) | .[0]
  ' "$job/verifier-result.json" > "$job/$receipt-receipt-query.json"
  api --json @"$job/$receipt-receipt-query.json" "$origin/api/ds/query" > "$job/$receipt-receipt-result.json"
  jq -e --arg receipt "$receipt_id" --slurpfile request "$job/$receipt-receipt-query.json" \
    --slurpfile evidence "$job/verifier-evidence.json" '
    first($evidence[0].streams[].values[] | .[1] | fromjson | select(.eventId == $receipt)) as $row
    | ($row | "\(.repository) · Run \(.runId) · Attempt \(.attempt) · Job \(.jobId) · Step \(.stepNumber) · \(.eventId) · \(.toolInput) · GitHub start \(.startedMs) ms · GitHub completion \(.completedMs) ms") as $line
    | $request[0].from == ($row.completedMs | tostring)
    and $request[0].to == ($row.completedMs + 1 | tostring)
    and $request[0].queries[0].maxLines == 1
    and .results.A.error == null
    and ([.results.A.frames[] | (.schema.fields | map(.name)) as $fields
      | .data.values | transpose[]
      | [ .[$fields | index("Line")], .[$fields | index("Time")], .[$fields | index("labels")] ]]
      == [[$line, $row.completedMs, {plow_source:"github_history"}]])
    and (tostring | test("UNPROJECTED_VERIFIER|verifier-decoys|privatePayload") | not)
  ' "$job/$receipt-receipt-result.json" > /dev/null
done

jq '
  .queries[0].expr |= ("{fixture_variant=" + ("verifier-decoys" | tojson) + "," + ltrimstr("{"))
' \
  "$job/wrapped-grafana-verifier-receipt-query.json" > "$job/missing-verifier-receipt-query.json"
api --json @"$job/missing-verifier-receipt-query.json" "$origin/api/ds/query" > "$job/missing-verifier-receipt-result.json"
jq -e '.results.A.error == null and
       ([.results.A.frames[]? | (.schema.fields | map(.name) | index("Line")) as $line
         | select($line != null) | .data.values[$line][]] == [])' "$job/missing-verifier-receipt-result.json" > /dev/null

for receipt in grafana-verifier wrapped-grafana-verifier platform-verifier missing-verifier; do
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-thread-details \
    node dashboard/enablement/grafana-mcp.ts "$job/$receipt-receipt-query.json" "$job/$receipt-receipt-result.json" \
    "$job/$receipt-receipt-mcp.json" --ignore-query-stats -p "$project" -f platform/compose.yaml
done
