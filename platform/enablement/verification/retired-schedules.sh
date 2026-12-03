legacy_ticks="SELECT id, target_service_name, target_handler_name, status FROM sys_invocation
  WHERE target_service_name IN ('PlowEtlSchedule', 'PlowOverviewSchedule') AND target_handler_name = 'tick'"
query_ticks() {
  curl -fsS --max-time 10 "http://$admin/query" -H 'Accept: application/json'     --json "$(jq -nc --arg query "$1" '{query:$query}')"
}
query_ticks "$legacy_ticks" | jq -e '.rows == []' > /dev/null
for entry in PlowEtlSchedule/ranking PlowOverviewSchedule/overview; do
  curl -fsS --max-time 10 "http://$ingress/$entry/tick/send?delay=8s"     --json '{}' -H 'Idempotency-Key: retired-tick' | jq -er .invocationId
done > "$job/retired-tick-ids.txt"
query_ticks "$legacy_ticks" | jq -e '.rows | length == 2 and all(.[]; .status == "scheduled")' > /dev/null
for ((attempt=0; attempt<18; attempt++)); do
  query_ticks "$legacy_ticks" > "$job/retired-tick-status.json"
  if jq -e '.rows | length == 2 and all(.[]; .status == "completed")' "$job/retired-tick-status.json" >/dev/null; then break; fi
  sleep 1
done
(( attempt < 18 ))
query_ticks "SELECT target_service_name, status FROM sys_invocation
  WHERE target_service_name IN ('PlowEtl', 'PlowOverview') AND target_handler_name = 'roll'
    AND idempotency_key LIKE 'roll-v1-%'" | jq -e '.rows == []' >/dev/null
