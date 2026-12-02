time_schedule_query=$(jq -nc --arg sql "SELECT idempotency_key FROM sys_invocation
  WHERE target_service_name = 'PlowCriticalPathSchedule' AND target_handler_name = 'tick'
    AND status = 'scheduled'" '{query:$sql}')
for ((attempt=0; attempt<30; attempt++)); do
  scheduled_time_cutoff=$(postgres "SELECT cutoff_ms FROM plow_read.timeline_publication")
  curl -fsS --max-time 10 "http://$admin/query" -H 'Accept: application/json' --json "$time_schedule_query" > "$job/time-schedule.json"
  if [[ -n $scheduled_time_cutoff ]] && (( scheduled_time_cutoff % 120000 == 0 )) &&
    jq -e --arg next "tick-v1-$((scheduled_time_cutoff + 120000))" '.rows | map(.idempotency_key) == [$next]' "$job/time-schedule.json" > /dev/null; then
    break
  fi
  sleep 1
done
(( attempt < 30 ))

time_cutoff=$(( $(date +%s%3N) + 900000 ))
time_fixture_start=$((time_cutoff - 20 * 3600000))
node dashboard/enablement/thread-trace-evidence.mjs "$time_fixture_start" |
  jq '.streams[].stream.fixture = "daily-critical-path"' > "$job/time-evidence.json"
loki_http loki/api/v1/push --json @"$job/time-evidence.json"
time_request=$(jq -nc --argjson cutoff "$time_cutoff" '{cutoffMs:$cutoff}')
invoke PlowCriticalPath/roll "$time_request" time-first > "$job/time-first.json"
invoke PlowCriticalPath/roll "$time_request" time-replay > "$job/time-replay.json"
diff -u "$job/time-first.json" "$job/time-replay.json"
[[ $(postgres "SELECT cutoff_ms - window_start_ms FROM plow_read.critical_path_summary") == 86400000 ]]
[[ $(postgres "SELECT count(*) FROM plow_read.model_call_share_series") == 25 ]]
time_query="SELECT p.cutoff_ms, p.duration_ms, p.model_ms,
  p.duration_ms = (SELECT sum(a.duration_ms) FROM plow_read.critical_path_by_activity a WHERE a.cutoff_ms = p.cutoff_ms)
    AND p.model_ms = (SELECT a.duration_ms FROM plow_read.critical_path_by_activity a
                     WHERE a.cutoff_ms = p.cutoff_ms AND a.classification = 'model_call') AS reconciled
  FROM plow_read.model_call_share_series p WHERE p.timestamp_ms = p.cutoff_ms"
jq -nc --arg sql "$time_query" '{
  from:"now-24h",to:"now",queries:[{refId:"A",datasource:{uid:"plow-runtime-postgres",type:"grafana-postgresql-datasource"},
    format:"table",rawQuery:true,rawSql:$sql}]
}' > "$job/time-query.json"
grafana_api ds/query --json @"$job/time-query.json" > "$job/time-grafana.json"
jq -e --argjson cutoff "$time_cutoff" '
  .results.A.frames[0].data.values as $v | $v[0]==[$cutoff] and $v[1][0]>0 and $v[2][0]>0 and $v[3]==[true]
' "$job/time-grafana.json"
