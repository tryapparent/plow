sql -c 'CREATE SCHEMA plow_load; CREATE ROLE plow_writer; GRANT USAGE ON SCHEMA plow_load TO plow_writer' > /dev/null
sql < load/postgres/migrations/spend/010-spend.sql > /dev/null
sql < load/postgres/migrations/spend/022-spend-investigation-coverage.sql > /dev/null
sql < load/postgres/migrations/ci-recovery/027-spend-investigation-stages.sql > /dev/null

coverage_uid=plow-ci-investigation-coverage
api "$origin/api/dashboards/uid/$coverage_uid" > "$job/ci-investigation-coverage-dashboard.json"
jq -e '.meta.provisioned' "$job/ci-investigation-coverage-dashboard.json" > /dev/null
jq '{from:"now-24h",to:"now",queries:[.dashboard.panels[]|select(.id==1)|.targets[0]]}' \
  "$job/ci-investigation-coverage-dashboard.json" > "$job/ci-investigation-coverage-request.json"

coverage_query() {
  local state=$1
  api --json @"$job/ci-investigation-coverage-request.json" "$origin/api/ds/query" \
    > "$job/ci-investigation-coverage-$state.json"
  jq -e '.results.A.frames[0].data.values | transpose |
    map({key:.[0],value:{retained:.[1],plow:.[2]}}) | from_entries' \
    "$job/ci-investigation-coverage-$state.json"
}

coverage_mcp() {
  local state=$1
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID="$coverage_uid" \
    node dashboard/enablement/grafana-mcp.ts "$job/ci-investigation-coverage-request.json" \
    "$job/ci-investigation-coverage-$state.json" "$job/ci-investigation-coverage-$state-mcp.json" \
    --ignore-query-stats -p "$project" -f "$job/compose.yaml"
}

coverage_publish() {
  local cutoff=$1
  local investigation=$2
  local unresolved=${3:-0}
  local batch
  batch=$(jq -nc --argjson cutoff "$cutoff" --argjson additions "$investigation" --argjson unresolved "$unresolved" '{
    cutoffMs:$cutoff, windowStartMs:($cutoff-86400000),
    pricingRevision:"price-fixture", attributionRevision:"attribution-fixture",
    partial:(($additions.ciInvestigation.spendSourcePartial // false) or $unresolved > 0),
    unresolvedReceipts:$unresolved,
    summary:({totals:{},categories:[],days:[]} + $additions), samples:[]
  }')
  sql -v batch="$batch" <<'SQL' > /dev/null
SET ROLE plow_writer;
SELECT plow_load.publish_spend(:'batch'::jsonb);
SQL
}

coverage_query missing | jq -e '.["Match status"] == {retained:"No 24-hour publication",plow:"Unknown"}
  and .["Observed usage receipts"].retained == "Unknown"
  and .["Receipt exclusions"].retained == "Unknown"
  and .["Source cutoff (UTC)"].retained == null' > /dev/null
coverage_mcp missing
coverage_publish 1796242500000 '{"ciInvestigation":{
  "exactActionRequests":4,"knownRunTargetRequests":0,"matchedRequests":0,"pricedRequests":0,"workflows":[]
}}'
coverage_query legacy | jq -e '.["Match status"] == {retained:"No matches observed",plow:"No matches observed"}
  and .["CI collection"].retained == "Unknown"
  and .["Exact-action requests"].retained == "4"
  and .["Observed usage receipts"].retained == "Unknown"
  and .["Priced usage receipts"].retained == "Unknown"
  and .["Receipt exclusions"].retained == "Unknown"
  and .["Ambiguous receipt IDs"].retained == "Unknown"' > /dev/null
coverage_mcp legacy

coverage_publish 1796242500001 '{"ciInvestigation":{
  "exactActionRequests":7,"knownRunTargetRequests":5,"matchedRequests":3,"pricedRequests":1,
  "coverage":{"observedReceipts":9,"pricedReceipts":2,"ambiguousReceiptIds":1,
    "exclusions":{"no_exact_action":2,"unknown_literal_target":2,"unknown_ci_run":1,"ambiguous_attempt":1}},
  "estimatedUsdNano":310000,"ciSourcePartial":false,"spendSourcePartial":true,"targetPartial":true,
  "workflows":[
    {"repository":"tryapparent/plow","workflowId":"11","matchedRequests":1,"pricedRequests":0,"estimatedUsdNano":null},
    {"repository":"tryapparent/plow","workflowId":"12","matchedRequests":1,"pricedRequests":1,"estimatedUsdNano":310000},
    {"repository":"example/plow","workflowId":"11","matchedRequests":1,"pricedRequests":0,"estimatedUsdNano":null}
  ]
}}' 2
coverage_query partial | jq -e '
  .["Observed usage receipts"] == {retained:"9",plow:"Unknown"}
  and .["Priced usage receipts"] == {retained:"2",plow:"Unknown"}
  and .["Receipt exclusions"].retained == "By reason below"
  and .["No exact action"] == {retained:"2",plow:null}
  and .["No literal CI target"].retained == "2"
  and .["CI run unavailable"].retained == "1"
  and .["Conflicting CI attempts"].retained == "1"
  and .["Ambiguous receipt IDs"].retained == "1"
  and .["Unresolved usage receipts"].retained == "2"
  and .["Usage publication"].retained == "Partial"
  and .["Outside verified recovery"] == null
  and .["Exact-action requests"] == {retained:"7",plow:"Unknown"}
  and .["Requests with known CI target"] == {retained:"5",plow:"Unknown"}
  and .["Matched requests"] == {retained:"3",plow:"2"}
  and .["Priced matches"] == {retained:"1",plow:"1"}
  and .["Estimated API cost (USD)"] == {retained:"0.00031",plow:"0.00031"}
  and .["Window start (UTC)"].retained == "2026-12-01 20:15:00.001"
  and .["Source cutoff (UTC)"].retained == "2026-12-02 20:15:00.001"
  and .["Published (UTC)"].retained != null
  and .["Attribution revision"].retained == "attribution-fixture"
  and .["Pricing revision"].retained == "price-fixture"
  and .["CI collection"].retained == "Complete"
  and .["Usage collection"].retained == "Partial"
  and .["Target evidence"].retained == "Partial"' > /dev/null
coverage_mcp partial

coverage_publish 1796242500002 '{"ciInvestigation":{
  "exactActionRequests":0,"knownRunTargetRequests":0,"matchedRequests":0,"pricedRequests":0,
  "coverage":{"observedReceipts":0,"pricedReceipts":0,"ambiguousReceiptIds":0,"exclusions":{}},
  "estimatedUsdNano":null,"ciSourcePartial":false,"spendSourcePartial":false,"targetPartial":false,"workflows":[]
}}'
coverage_query zero | jq -e '
  .["Match status"] == {retained:"No matches observed",plow:"No matches observed"}
  and .["Observed usage receipts"] == {retained:"0",plow:"Unknown"}
  and .["Priced usage receipts"] == {retained:"0",plow:"Unknown"}
  and .["Receipt exclusions"].retained == "None observed"
  and .["Ambiguous receipt IDs"].retained == "0"
  and .["Usage publication"].retained == "Complete"
  and .["Matched requests"] == {retained:"0",plow:"0"}
  and .["Priced matches"] == {retained:"0",plow:"0"}
  and .["Estimated API cost (USD)"] == {retained:"Unknown",plow:"Unknown"}
  and .["Target evidence"].retained == "Complete"' > /dev/null
coverage_mcp zero
printf 'Grafana Viewer and MCP verified the published CI investigation coverage.\n'

for migration in 018-spend-action-evidence 021-spend-ci-investigation-receipts 023-spend-opportunities; do
  sql < "load/postgres/migrations/spend/$migration.sql" > /dev/null
done
coverage_publish 1796242500003 '{
  "ciInvestigation":{"ciSourcePartial":false,"spendSourcePartial":false,"targetPartial":false},
  "spendOpportunities":{"revision":"fixture-ranking","unverifiedRuns":0,"ambiguousRequests":0,
    "candidates":[{"repository":"example/app","workflowId":"11","recoveredRuns":5,"exampleRunId":"20",
      "failedAttempt":1,"recoveredAtMs":1796242499000,"matchedRequests":0,"pricedRequests":0,"pricedRuns":0}]}
}' 2
api "$origin/api/dashboards/uid/plow-time-tokens" | jq '{
  from:"now-24h",to:"now",queries:[.dashboard.panels[]|select(.id==45)|.targets[0]]
}' > "$job/spend-opportunities-request.json"
api --json @"$job/spend-opportunities-request.json" "$origin/api/ds/query" > "$job/spend-opportunities-response.json"
jq -e '.results.A.frames[0] | .data.values as $values |
  [.schema.fields[].name] | to_entries | map({key:.value,value:$values[.key]}) | from_entries |
  .Workflow == ["app · #11","1 of 3 candidates · Usage publication partial · 2 unresolved receipts · Usage collection complete"]
  and .Reruns == [5,null] and .["Est. spend"] == ["Unknown",null]
  and .["Partial usage coverage"] == [true,true]
  and .["Partial usage publication"] == [true,true]
  and .["Partial usage collection"] == [false,false]
  and .["Unresolved usage receipts"] == [2,2]' "$job/spend-opportunities-response.json" > /dev/null
PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-time-tokens \
  node dashboard/enablement/grafana-mcp.ts "$job/spend-opportunities-request.json" \
  "$job/spend-opportunities-response.json" "$job/spend-opportunities-mcp.json" \
  --ignore-query-stats -p "$project" -f "$job/compose.yaml"
