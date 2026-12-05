sql -c 'CREATE SCHEMA plow_load; CREATE ROLE plow_writer' > /dev/null
for migration in \
  007-pr-cycle-time pr-cycle-time/030-repository-pr-cycle-time \
  spend/010-spend spend/018-spend-action-evidence spend/021-spend-ci-investigation-receipts \
  spend/022-spend-investigation-coverage spend/023-spend-opportunities \
  time/011-critical-path-summary time/013-time-anomalies time/017-activity-coverage \
  time/019-critical-path-window time/020-time-anomaly-impact time/030-anomaly-comparison; do
  sql < "load/postgres/migrations/$migration.sql" > /dev/null
done

readout() {
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp bash dashboard/enablement/verify.sh --mcp-readout "$1" \
    -p "$project" -f "$job/compose.yaml" | tee "$job/repository-readout-$2.json"
}

readout example/app unpublished | jq -e '
  .repository_health.status == "unavailable" and .repository_health.periods == {}
  and .persistent_bottlenecks.coverage == null and .persistent_bottlenecks.candidates == []
  and .recent_regressions.runtime_coverage == null
  and .recent_regressions.spend_coverage == null and .recent_regressions.runtime_leads == []
' > /dev/null

sql > /dev/null <<'SQL'
SELECT plow_load.publish_pr_cycle_time(jsonb_build_object(
  'cutoffMs', 1796335200000, 'partial', true, 'days', (SELECT jsonb_agg('{}'::jsonb) FROM generate_series(1,28)),
  'deliveryCycle', '{
    "threadPartial":true, "usagePartial":true, "comparisons":[{
      "repository":"example/app", "comparisonStatus":"partial-evidence",
      "spendComparisonStatus":"partial-evidence",
      "recent":{"period":"recent","mergedCount":10,"timedCount":3,"pricedCount":0,"averageElapsedMs":42000},
      "baseline":{"period":"baseline","mergedCount":0,"timedCount":0,"pricedCount":0}
    }]}'::jsonb));
SELECT plow_load.publish_spend('{
  "cutoffMs":1796335200001,"windowStartMs":1796248800001,"partial":true,"unresolvedReceipts":2,
  "pricingRevision":"fixture","attributionRevision":"fixture","samples":[],
  "summary":{"totals":{},"categories":[],"days":[],
    "ciInvestigation":{"ciSourcePartial":false,"spendSourcePartial":false,"targetPartial":false},
    "anomalyCoverage":{"status":"incomplete_collection","sourcePartial":false},
    "spendOpportunities":{"revision":"fixture","candidates":[
      {"repository":"example/app-other","workflowId":"1","recoveredRuns":9},
      {"repository":"example/app-other","workflowId":"2","recoveredRuns":8},
      {"repository":"example/app-other","workflowId":"3","recoveredRuns":7},
      {"repository":"example/app","workflowId":"4","recoveredRuns":3,"exampleRunId":"20",
       "failedAttempt":1,"matchedRequests":1,"pricedRequests":0,"pricedRuns":0}]}}}');
SELECT plow_load.publish_critical_path_summary('{
  "version":1,"cutoffMs":1796335200002,"windowStartMs":1796248800002,"partial":false,"ciPartial":false,
  "summary":{"total":{},"categories":[],"points":[],
    "anomalyRevision":"latest-hour-prior-hourly-total-5-samples-50-percent-v1",
    "anomalyCoverage":{"status":"outliers","recentGroups":3,"eligibleGroups":3},
    "anomalies":[
      {"activity":"Compilation","metric":"runtime_ms","observed":200,"baseline":100,"sampleSize":8,"increase":100,
       "comparison":{"recentSampleSize":1,"recentPerObservation":200,"priorPerObservation":230},
       "observedCommit":{"repository":"example/app","runId":"20","attempt":"1"},
       "reference":{"plowSource":"github_history","timestampNs":"1796335199999000000",
         "lineSha256":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"}},
      {"activity":"Other compilation","increase":800,"observedCommit":{"repository":"example/app-other"}},
      {"activity":"Unattributed","increase":900}]}}');
SQL

readout example/app partial | jq -e '
  .repository_health.status == "partial-evidence"
  and (.repository_health.periods.recent | .cutoff_ms == 1796335200000 and .timed_count == 3
    and .merged_count == 10 and .priced_count == 0 and .average_usd_nano == null)
  and .repository_health.periods.baseline.average_elapsed_ms == null
  and (.persistent_bottlenecks.coverage | .cutoff_ms == 1796335200001 and .partial_usage and .unresolved_receipts == 2)
  and (.persistent_bottlenecks.candidates | length == 1 and (.[0] | .workflow_id == "4"
    and .recovered_runs == 3 and .matched_requests == 1 and .priced_requests == 0 and .estimated_usd_nano == null
    and (.evidence_url | endswith("example%2Fapp&var-workflow=4&var-cutoff=1796335200001"))))
  and .recent_regressions.runtime_coverage.cutoff_ms == 1796335200002
  and .recent_regressions.spend_coverage.cutoff_ms == 1796335200001
  and (.recent_regressions.runtime_leads | length == 1 and (.[0] |
    .latest_hour_ms == 200 and .prior_hourly_mean_ms == 100
    and .recent_observations == 1 and .prior_observations == 8 and .prior_mean_ms == 230
    and .attempt_url == "https://github.com/example/app/actions/runs/20/attempts/1"
    and (.receipt_url | contains("plow-wait-receipt/wait-anomaly-receipt?digest="))))
' > /dev/null

readout example/app-empty empty | jq -e '
  .repository_health.status == "unavailable" and .repository_health.periods == {}
  and .persistent_bottlenecks.candidates == [] and .recent_regressions.runtime_leads == []
  and .persistent_bottlenecks.coverage.available and .recent_regressions.runtime_coverage.status == "outliers"
' > /dev/null

if [[ ${1:-} != --repository-readout ]]; then
  source dashboard/enablement/overview/session-decision.sh
  source dashboard/enablement/overview/pr-phase-stats.sh
  source dashboard/enablement/overview/pr-heatmaps.sh
fi

# The remaining Dashboard checks load their own archived fixture and publications.
sql -c 'DROP SCHEMA plow_load CASCADE; DROP OWNED BY plow_writer; DROP ROLE plow_writer' >> "$job/seed.log" 2>&1
printf 'Grafana MCP repository readout verified unpublished, partial and exact empty states.\n'
