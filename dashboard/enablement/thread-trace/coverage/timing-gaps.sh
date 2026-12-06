timing_gaps_query() {
  local case_name=$1 thread=$2 from=$3 to=$4
  jq -e --arg thread "'$thread'" --arg from "$from" --arg to "$to" '
    {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==7) | .targets[0]
      | .rawSql |= gsub("\\$\\{thread:sqlstring\\}"; $thread)]}
  ' "$job/dashboard.json" > "$job/timing-$case_name-query.json"
}

timing_gaps_case() {
  local case_name=$1 thread=$2 from=$3 to=$4
  timing_gaps_query "$@"
  api --json @"$job/timing-$case_name-query.json" "$origin/api/ds/query" > "$job/timing-$case_name-result.json"
}

verify_timing_gaps() {
  timing_gaps_case positive fixture:thread-selected "$start" "$cutoff"
  timing_gaps_case zoomed fixture:thread-selected "$((start+46010))" "$((start+46020))"
  timing_gaps_case zero fixture:critical-a "$start" "$cutoff"
  timing_gaps_case missing fixture:missing "$start" "$cutoff"
  timing_gaps_case running fixture:observed-running "$start" "$cutoff"
  [[ $(db "SELECT unknown FROM plow_read.thread_trace_threads
           WHERE thread_key = 'fixture:pre-execution'") == 2 ]]
  db "SELECT timing_gap_windows FROM plow_read.thread_trace_threads WHERE thread_key = 'fixture:pre-execution'" |
    jq -e --argjson no_queue "$((start+14000))" --argjson had_start "$((start+17000))" '
      sort_by(.toMs) == [{fromMs:0,toMs:$no_queue},{fromMs:0,toMs:$had_start}]
    ' > /dev/null
  local cutoff_seconds cutoff_utc
  # A running observation supplies a lower bound for the gap, never an end.
  db "SELECT timing_gap_windows FROM plow_read.thread_trace_threads
      WHERE thread_key = 'fixture:observed-running'" |
    jq -e --argjson start "$((cutoff - 15000))" '. == [{fromMs: $start, toMs: 0}]' > /dev/null
  cutoff_seconds=$(date -u -d "@$((coverage_cutoff / 1000))" '+%F %T')
  printf -v cutoff_utc '%s.%03d' "$cutoff_seconds" "$((coverage_cutoff % 1000))"
  if ! jq -es --arg cutoff "$cutoff_utc" '
    map(.results.A.frames[0].data.values) as $values |
    $values[0] == $values[1] and
    $values[0][0] == ["Total across published thread",
      "Codex calls · request clock unavailable", "Codex calls · result clock unavailable"] and
    $values[0][1] == [2,1,1] and
    $values[2][0:2] == [["No records with unknown timing"],[0]] and
    $values[3][0:2] == [["Thread unavailable in this publication"],[null]] and
    $values[4][0:2] == [["Total across published thread","T3 runs · start or end clock unavailable"],[1,1]] and
    all($values[][2][]; . == $cutoff)
  ' "$job"/timing-{positive,zoomed,zero,missing,running}-result.json > /dev/null; then
    printf 'Timing gaps fixture expected source cutoff %s\n' "$cutoff_utc" >&2
    jq -c '{fixture: input_filename, rows: .results.A.frames[0].data.values}' \
      "$job"/timing-{positive,zoomed,zero,missing,running}-result.json >&2
    return 1
  fi

  jq -n --slurpfile positive "$job/timing-positive-query.json" --slurpfile zero "$job/timing-zero-query.json"     --slurpfile missing "$job/timing-missing-query.json" '
    $positive[0] | .queries += [($zero[0].queries[0] | .refId = "B"), ($missing[0].queries[0] | .refId = "C")]
  ' > "$job/timing-mcp-query.json"
  api --json @"$job/timing-mcp-query.json" "$origin/api/ds/query" > "$job/timing-direct.json"
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-thread-details \
    node dashboard/enablement/grafana-mcp.ts "$job/timing-mcp-query.json" "$job/timing-direct.json" \
    "$job/timing-mcp.json" --ignore-query-stats -p "$project" -f platform/compose.yaml
}

verify_legacy_timing_gaps() {
  local legacy_cutoff
  legacy_cutoff=$(db 'SELECT cutoff_ms+1 FROM plow_read.thread_trace_publication')
  jq -n --argjson cutoff "$legacy_cutoff" '{
    version:1, cutoffMs:$cutoff, windowStartMs:($cutoff-172800000), partial:false, ciPartial:false,
    unlinkedCodex:0, threads:[{threadKey:"fixture:thread-selected",unknown:3,spans:[],criticalPath:[]}]
  }' | compose exec -T plow-etl sh -ec '
    export PGPASSWORD=$(cat "$PLOW_ETL_WRITER_PASSWORD_FILE")
    exec node load/postgres/publish.ts publish-thread-traces
  ' > "$job/timing-legacy-publication.json"
  timing_gaps_case legacy fixture:thread-selected "$start" "$legacy_cutoff"
  jq -e '.results.A.frames[0].data.values[0:2] == [["Reason breakdown unavailable for this publication"],[3]]' \
    "$job/timing-legacy-result.json" > /dev/null
}
