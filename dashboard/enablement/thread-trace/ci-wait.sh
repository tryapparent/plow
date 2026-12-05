[[ $(db "SELECT name, activity_classification, status, start_ms - $start, end_ms - $start
        FROM plow_read.thread_trace_spans WHERE thread_key = 'fixture:watched-ci'
        AND activity_classification IN ('ci_wait', 'notification_wait')") == 'Waiting for CI · PR #84|ci_wait|failure|30000|80000' ]]
[[ $(db "SELECT evidence_id FROM plow_read.thread_trace_spans WHERE thread_key = 'fixture:watched-ci'
        AND parent = 'ci-wait:watch-result' AND activity_classification = 'ci_execution'
        ORDER BY evidence_id") == $'watched-earlier-job\nwatched-job\nwatched-parallel-job' ]]
[[ $(db "SELECT bool_and(parent = '') FROM plow_read.thread_trace_spans WHERE evidence_id = 'new-head-attempt'") == t ]]
[[ $(db "SELECT sum(end_ms - start_ms) FROM plow_read.thread_critical_path WHERE thread_key = 'fixture:watched-ci'
        AND classification IN ('ci_wait', 'ci_queue', 'ci_execution')") == 50000 ]]
[[ $(db "SELECT coalesce(investigation,classification),sum(end_ms-start_ms)
        FROM plow_read.span_operation_time WHERE thread_key = 'fixture:watched-ci'
        AND classification IN ('ci_wait', 'ci_queue', 'ci_execution')
        GROUP BY 1 ORDER BY 1") == $'CI job · Earlier check|9000\nCI job · Test and build|22000\ncat|1000\nci_queue|8000\nci_wait|7000\nhead|1000\nnpm ci|2000' ]]
[[ $(db "SELECT count(DISTINCT span_id) = 1 AND bool_and(estimated)
        FROM plow_read.span_operation_time t JOIN plow_read.thread_trace_spans s
          ON (t.thread_key,t.span_id) = (s.thread_key,s.id)
        WHERE t.thread_key = 'fixture:watched-ci' AND t.investigation IN ('npm ci','cat','head')
        AND s.url LIKE '%/runs/94/job/940#step:1:1'") == t ]]
[[ $(db "SELECT unknown, timing_gaps @> '[{\"reason\":\"github_actions_job_missing_clock\",\"count\":1}]'
        FROM plow_read.thread_trace_threads WHERE thread_key = 'fixture:watched-ci'") == '1|t' ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans
        WHERE evidence_id IN ('watched-attempt', 'watched-clockless-attempt', 'watched-skipped-job',
                              'watched-carried-job', 'watched-incomplete-job')
        AND activity_classification = 'ci_execution'") == 0 ]]

jq --arg from "$start" --arg to "$cutoff" '
  {from:$from, to:$to, queries:[.dashboard.panels[] | select(.id == 12) | .targets[]]}
' "$job/overview-dashboard.json" > "$job/ci-wait-overview-query.json"
api -H 'Content-Type: application/json' --data-binary @"$job/ci-wait-overview-query.json" "$origin/api/ds/query" |
  jq -e '.results.A.frames[0].data.values[0] | index("Waiting for CI") != null' > /dev/null
