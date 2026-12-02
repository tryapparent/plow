[[ $(db "SELECT classification, start_ms - $start, end_ms - $start FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:critical-overlap' AND start_ms >= $((start+3000)) ORDER BY start_ms") == \
  $'model_call|4000|23000\ncommand_execution|23000|24000\nmodel_call|24000|24250\nunlabeled|24250|25000\nmodel_call|25000|32000\nscheduled_wait|32000|49000\nunlabeled|49000|50000\nmodel_call|50000|60000\nagent_handoff_wait|60000|80000\nunlabeled|80000|81000\nmodel_call|81000|90000' ]]
[[ $(db "SELECT activity_classification, name FROM plow_read.thread_trace_spans
        WHERE thread_key = 'fixture:critical-overlap' AND id LIKE 'gap:%' ORDER BY start_ms") == \
  $'scheduled_wait|Observed run end to scheduled request\nagent_handoff_wait|Observed run end to agent handoff' ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans
        WHERE name = 'T3 admission wait' OR activity_classification = 'admission_wait'") == 0 ]]
jq '{dashboard:.}' dashboard/fixtures/archived-dashboards/plow-overview.json > "$job/overview-dashboard.json"
jq -e --arg from "$start" --arg to "$cutoff" '
  (.dashboard.panels[] | select(.id == 13) | .fieldConfig.defaults.mappings[0].options) as $labels |
  select($labels.scheduled_wait.text == "Between scheduled runs"
    and $labels.agent_handoff_wait.text == "Waiting for agent handoff") |
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id == 12) | .targets[0]]}
' "$job/overview-dashboard.json" > "$job/overview-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/overview-query.json" "$origin/api/ds/query" > "$job/overview-panel.json"
jq -e '.results.A.frames[0].data.values[0] |
  index("Between scheduled runs") == null and index("Waiting for agent handoff") != null and index("Admission wait") == null
' "$job/overview-panel.json" > /dev/null
