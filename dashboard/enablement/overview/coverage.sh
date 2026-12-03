sql -c "UPDATE plow_load.spend
  SET cutoff_ms = $critical_cutoff, window_start_ms = $critical_cutoff - 86400000, partial = false" > /dev/null
api "$origin/api/dashboards/uid/plow-health" > "$job/plow-health.json"
jq -e '.meta.provisioned and any(.dashboard.panels[]; .datasource.uid == "plow-collection-status")' "$job/plow-health.json" > /dev/null
overview_query plow-health 16 health-recent | jq -e --argjson start "$trace_start" --argjson cutoff "$critical_cutoff" '
  .Output == ["Time and Tokens","Estimated spend","Thread traces"] and .Freshness == ["Recent","Recent","Recent"]
  and .Coverage == ["Partial","Complete","Complete"] and .Snapshot == [null,null,null]
  and all(.["Source cutoff"][]; type == "number") and all(.Published[]; type == "number")
  and .["Source cutoff"][2] == $cutoff and .["Trace window start (UTC)"] == [null,null,$start]
  and .["Trace source partial"] == [null,null,false] and .["CI source partial"] == [null,null,false]
  and .["Unlinked Codex records"] == [null,null,0]
' > /dev/null
overview_query plow-health 18 health-coverage-legacy | jq -e --argjson cutoff "$critical_cutoff" '
  .Reason == ["Input diagnostics unavailable"] and .["Cutoff (UTC)"] == [$cutoff]
' > /dev/null
sql -c "UPDATE plow_read.thread_trace_publication SET diagnostics =
  jsonb_build_object('inputAvailable', true, 'inputGaps', '[]'::jsonb, 'revisionConflicts', 0)" > /dev/null
overview_query plow-health 18 health-coverage-complete | jq -e '.Reason == ["No input or revision gaps"]' > /dev/null
sql -c "UPDATE plow_read.thread_trace_publication SET diagnostics =
  jsonb_build_object('inputAvailable', true, 'revisionConflicts', 2, 'inputGaps', jsonb_build_array(
    jsonb_build_object('source', 'codex_calls', 'reason', 'invalid_record', 'fromMs', window_start_ms, 'toMs', cutoff_ms)))" > /dev/null
overview_query plow-health 18 health-coverage-diagnostics | jq -e --argjson start "$trace_start" --argjson cutoff "$critical_cutoff" '
  .Source == ["Codex calls","Transform"]
  and .Reason == ["Invalid source record","2 revision conflicts excluded"]
  and .["From (UTC)"] == [$start,null] and .["To (UTC)"] == [$cutoff,null]
  and .["Cutoff (UTC)"] == [$cutoff,$cutoff]
' > /dev/null
sql -c 'UPDATE plow_read.thread_trace_publication SET ci_partial = true, unlinked_codex = 3' > /dev/null
overview_query plow-health 16 health-trace-partial | jq -e '
  .Freshness[2] == "Recent" and .Coverage[2] == "Partial"
  and .["Trace source partial"][2] == false and .["CI source partial"][2] == true and .["Unlinked Codex records"][2] == 3
' > /dev/null
PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-health \
  node dashboard/enablement/grafana-mcp.ts "$job/health-trace-partial-request.json" \
  "$job/health-trace-partial.json" "$job/health-trace-partial-mcp.json" \
  --ignore-query-stats -p "$project" -f "$job/compose.yaml"
sql -c 'UPDATE plow_read.thread_trace_publication SET window_start_ms = window_start_ms - 3600000, cutoff_ms = cutoff_ms - 3600000' > /dev/null
overview_query plow-health 16 health-trace-stale | jq -e '.Freshness[2] == "Stale" and .Coverage[2] == "Partial"' > /dev/null
sql -c 'DELETE FROM plow_read.critical_path_summary; UPDATE plow_load.spend SET cutoff_ms = cutoff_ms - 3600000, window_start_ms = window_start_ms - 3600000' > /dev/null
sql -c 'DELETE FROM plow_read.thread_trace_publication' > /dev/null
overview_query plow-health 16 health-missing-and-stale | jq -e '
  .Freshness == ["No publication","Stale","No publication"] and .Coverage == ["Unknown","Complete","Unknown"]
  and .["Source cutoff"][0] == null and .Published[0] == null
  and .["Source cutoff"][2] == null and .Published[2] == null
  and .["Trace window start (UTC)"][2] == null and .["Trace source partial"][2] == null
  and .["CI source partial"][2] == null and .["Unlinked Codex records"][2] == null
' > /dev/null
overview_query plow-health 18 health-coverage-pending | jq -e '.Reason == ["No publication"]' > /dev/null
printf 'Grafana Viewer matched recent, missing and stale pipeline publications.\n'
