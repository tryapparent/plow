[[ $(db "SELECT name, activity_classification, status, start_ms - $start, end_ms - $start
        FROM plow_read.thread_trace_spans WHERE thread_key = 'fixture:watched-ci'
        AND activity_classification IN ('ci_wait', 'notification_wait')") == 'Waiting for CI · PR #84|ci_wait|failure|30000|80000' ]]
[[ $(db "SELECT evidence_id FROM plow_read.thread_trace_spans WHERE thread_key = 'fixture:watched-ci'
        AND parent = 'ci-wait:watch-result' AND activity_classification = 'ci_execution'") == 'watched-job' ]]
[[ $(db "SELECT bool_and(parent = '') FROM plow_read.thread_trace_spans WHERE evidence_id = 'new-head-attempt'") == t ]]
[[ $(db "SELECT sum(end_ms - start_ms) FROM plow_read.thread_critical_path WHERE thread_key = 'fixture:watched-ci'
        AND classification IN ('ci_wait', 'ci_queue', 'ci_execution')") == 50000 ]]

api "$origin/api/dashboards/uid/plow-overview" |
  jq --arg from "$start" --arg to "$cutoff" '
    {from:$from, to:$to, queries:[.dashboard.panels[] | select(.id == 12) | .targets[]]}
  ' > "$job/ci-wait-overview-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/ci-wait-overview-query.json" "$origin/api/ds/query" |
  jq -e '.results.A.frames[0].data.values[0] | index("Waiting for CI") != null' > /dev/null
