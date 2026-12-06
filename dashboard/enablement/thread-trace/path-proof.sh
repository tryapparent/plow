[[ $(db "WITH ordered AS (
  SELECT thread_key, classification, start_ms, end_ms, span_id, estimated,
         lag(end_ms) OVER (PARTITION BY thread_key ORDER BY start_ms) AS prior_end,
         lag(classification) OVER (PARTITION BY thread_key ORDER BY start_ms) AS prior_class,
         lag(span_id) OVER (PARTITION BY thread_key ORDER BY start_ms) AS prior_span
  FROM plow_read.thread_critical_path
), bounds AS (
  SELECT thread_key, min(start_ms) AS start_ms, max(end_ms) AS end_ms FROM plow_read.thread_trace_spans
  WHERE source NOT IN ('t3_history', 'transform') OR id NOT LIKE 'operation:%'
  GROUP BY thread_key HAVING min(start_ms) < max(end_ms)
), path AS (
  SELECT thread_key, min(start_ms) AS start_ms, max(end_ms) AS end_ms
  FROM ordered GROUP BY thread_key
)
SELECT EXISTS (SELECT FROM ordered WHERE classification = 'unlabeled')
  AND EXISTS (SELECT FROM ordered WHERE classification <> 'unlabeled')
  AND NOT EXISTS (SELECT FROM ordered WHERE classification IN ('File inspection', 'Rust test', 'Rust build'))
  AND NOT EXISTS (SELECT FROM ordered WHERE prior_end IS NOT NULL
                  AND (prior_end <> start_ms OR (NOT estimated AND prior_class = classification AND prior_span IS NOT DISTINCT FROM span_id)))
  AND NOT EXISTS (SELECT FROM bounds FULL JOIN path USING (thread_key, start_ms, end_ms) WHERE bounds.thread_key IS NULL OR path.thread_key IS NULL)") == t ]]
[[ $(db "SELECT classification, start_ms - $start, end_ms - $start, estimated
         FROM plow_read.thread_critical_path WHERE thread_key = 'fixture:observed-running'") == 'running|95000|103000|f' ]]

[[ $(db "SELECT classification, min(start_ms) - $start, max(end_ms) - $start FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:critical-a' GROUP BY classification ORDER BY min(start_ms)") == $'command_execution|8000|30000\nmodel_call|30000|38000' ]]
[[ $(db "SELECT classification, start_ms - $start, end_ms - $start FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:critical-b' ORDER BY start_ms") == $'unlabeled|8000|12000\ncommand_execution|12000|29000' ]]
[[ $(db "SELECT classification, sum(least(end_ms, $((start+27000))) - greatest(start_ms, $((start+11000))))
         FROM plow_read.thread_critical_path
         WHERE thread_key IN ('fixture:critical-a','fixture:critical-b')
           AND end_ms > $((start+11000)) AND start_ms < $((start+27000))
         GROUP BY classification ORDER BY classification") == $'command_execution|31000\nunlabeled|1000' ]]
[[ $(db "SELECT count(DISTINCT span_id) = 4 AND sum(end_ms-start_ms) = 22000
        FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:critical-a' AND classification = 'command_execution'") == t ]]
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

[[ $(db "SELECT classification, start_ms - $start, end_ms - $start, span_id
        FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:process-observer' AND classification IN ('ci_wait', 'process_wait')
        ORDER BY start_ms") == $'process_wait|4000|5000|codex:16:process-observerobserver-prior-cell\nci_wait|23000|24000|codex:16:process-observerobserver-wait-ci\nprocess_wait|26000|30000|codex:16:process-observerobserver-wait-rollout\nprocess_wait|35000|36000|codex:16:process-observerobserver-ambiguous-wait\nprocess_wait|36000|37000|codex:16:process-observerobserver-legacy-wait' ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans
        WHERE thread_key = 'fixture:process-observer' AND name IN ('Wait · process link unresolved', 'Wait · cell handle missing')
          AND parent = 'run:process-observer' AND activity_classification = 'process_wait'") == 2 ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:process-observer' AND span_id IN (
          'codex:16:process-observerobserver-ambiguous-wait', 'codex:16:process-observerobserver-legacy-wait'
        ) AND investigation IS NULL") == 2 ]]
[[ $(db "SELECT child.name, parent.name, child.start_ms - $start, child.end_ms - $start
        FROM plow_read.thread_trace_spans child JOIN plow_read.thread_trace_spans parent
          ON child.thread_key = parent.thread_key AND child.parent = parent.id
        WHERE child.thread_key = 'fixture:render-process' AND parent.activity_classification = 'wait_group'
          AND child.start_ms < $start + 68000
        ORDER BY child.start_ms") == $'Poll · render.sh|Wait for render.sh|12000|15000\nPoll · render.sh|Wait for render.sh|18000|19000\nPoll · render.sh|Wait for render.sh|21000|26000\nPoll · render.sh|Wait for render.sh|29000|38000\nPoll · cargo build|Wait for cargo build|43000|47000\nPoll · apparent video narrator|Wait for apparent video narrator|50000|52000\nPoll · cargo check|Wait for cargo check|53000|55000\nGuarded push|Guarded push|61000|64000' ]]
[[ $(db "SELECT tool_input FROM plow_read.thread_trace_spans
        WHERE thread_key = 'fixture:render-process' AND name = 'Wait for render.sh'") == 'exec_command: kill -TERM 100 && /fixture/bin/t3-build --jobs 1 -- bash /fixture/render.sh' ]]
[[ $(db "SELECT evidence_id, name FROM plow_read.thread_trace_spans
        WHERE evidence_id IN ('render-grafana-wrapper','render-git-stage','render-parallel-command')
        ORDER BY evidence_id") == \
  $'render-git-stage|Git staging\nrender-grafana-wrapper|Grafana API request\nrender-parallel-command|Parallel shell commands' ]]
[[ $(db "SELECT child.name, parent.name, child.start_ms - $start, child.end_ms - $start
        FROM plow_read.thread_trace_spans child JOIN plow_read.thread_trace_spans parent
          ON child.thread_key = parent.thread_key AND child.parent = parent.id
        WHERE child.thread_key = 'fixture:process-observer' AND child.source = 'github_history'
        ORDER BY child.start_ms") == $'CI job queue|Main CI|10000|12000\nCI job · Verify main #311|Main CI|12000|23000\nVerify source|CI job · Verify main #311|13000|22000' ]]
jq --argjson from "$((start+14000))" --argjson to "$((start+14500))" -n '{
  from:($from|tostring),to:($to|tostring),queries:[{refId:"A",view:"threadTrace",threadId:"fixture:process-observer",
    datasource:{type:"plow-thread-trace-datasource",uid:"plow-thread-trace"}}]
}' > "$job/observer-lookup.json"
observer_id=$(api --json @"$job/observer-lookup.json" "$origin/api/ds/query" | jq -er '.results.A.frames[0].data.values[0][0]')
curl -fsS --max-time 10 "http://$tempo/api/traces/$observer_id" > "$job/observer-tempo.json"
jq -e '
  [.batches[].scopeSpans[].spans[]] as $spans |
  first($spans[] | select(.name | startswith("Post-merge verification"))) as $group |
  first($spans[] | select(.name == "Main CI")) as $ci |
  first($spans[] | select(.name == "Poll · post-merge verification")) as $poll |
  first($spans[] | select(.name == "CI job · Verify main #311")) as $job |
  first($spans[] | select(.name == "Verify source")) as $step |
  $job.parentSpanId == $ci.spanId and $step.parentSpanId == $job.spanId
  and $ci.parentSpanId == $group.spanId and $poll.parentSpanId == $ci.spanId
  and ($poll.attributes | any(.key == "plow.evidence.query"))
  and ($ci.attributes | any(.key == "plow.source.url" and (.value.stringValue | endswith("/runs/310/attempts/1"))))
  and ($group.attributes | any(.key == "plow.timing.basis"))
' "$job/observer-tempo.json" > /dev/null

[[ $(db "SELECT child.name, parent.name, child.start_ms - $start, child.end_ms - $start
        FROM plow_read.thread_trace_spans child JOIN plow_read.thread_trace_spans parent
          ON child.thread_key = parent.thread_key AND child.parent = parent.id
        WHERE child.thread_key = 'fixture:exact-ci-observer' AND child.source = 'github_history'
        ORDER BY child.start_ms") == $'CI job queue|Wait for GitHub Actions · 410/1|10000|12000\nCI job · Verify main #411|Wait for GitHub Actions · 410/1|12000|23000' ]]
[[ $(db "SELECT classification, start_ms - $start, end_ms - $start
        FROM plow_read.thread_critical_path
        WHERE thread_key = 'fixture:exact-ci-observer' AND classification IN ('ci_wait', 'process_wait')
        ORDER BY start_ms") == $'process_wait|14000|15000\nprocess_wait|16000|20000\nprocess_wait|26000|27000' ]]
[[ $(db "SELECT count(*) FROM plow_read.thread_trace_spans
        WHERE thread_key = 'fixture:exact-ci-observer' AND url <> '' AND id LIKE '%exact-ambiguous-poll'") == 0 ]]
[[ $(db "SELECT investigation, end_ms-start_ms, span_id
        FROM plow_read.span_operation_time WHERE thread_key = 'fixture:literal-ci-observer'
        AND classification = 'ci_execution'") == 'CI job · Verify main|1000|ci:12:fixture/repo3:5101:1ffffffffffffffffffffffffffffffffffffffff/job/511' ]]

jq --arg from "$((start+14000))" --arg to "$((start+15000))" '
  .from = $from | .to = $to | .queries[0].threadId = "fixture:exact-ci-observer"
' "$job/observer-lookup.json" > "$job/exact-observer-lookup.json"
exact_observer_id=$(api --json @"$job/exact-observer-lookup.json" "$origin/api/ds/query" | jq -er '.results.A.frames[0].data.values[0][0]')
curl -fsS --max-time 10 "http://$tempo/api/traces/$exact_observer_id" > "$job/exact-observer-tempo.json"
jq -e '
  [.batches[].scopeSpans[].spans[]] as $spans |
  first($spans[] | select(.name == "Wait for GitHub Actions · 410/1")) as $group |
  first($spans[] | select(.name == "Parallel process wait")) as $poll |
  first($spans[] | select(.name == "CI job · Verify main #411")) as $job |
  $poll.parentSpanId == $group.spanId and $job.parentSpanId == $group.spanId
  and ($poll.attributes | any(.key == "plow.source.url" and (.value.stringValue | endswith("/runs/410/attempts/1"))))
  and ($spans | all(.name != "CI job · Verify main #412"))
' "$job/exact-observer-tempo.json" > /dev/null

[[ $(db "SELECT operation, sum(end_ms-start_ms) FROM plow_read.span_operation_time
        WHERE thread_key = 'fixture:render-process' AND operation IN ('Guarded push','Parallel process poll','File editing')
        GROUP BY operation ORDER BY operation") == $'File editing|1000\nGuarded push|3000\nParallel process poll|1000' ]]
[[ $(db "SELECT name, end_ms-start_ms FROM plow_read.thread_trace_spans
        WHERE thread_key = 'fixture:render-process' AND evidence_id = 'dashboard-proof-cell-wait'") == 'Dashboard verification|1000' ]]
[[ $(db "SELECT classification, sum(end_ms-start_ms) FROM plow_read.span_operation_time
        WHERE thread_key = 'fixture:process-observer' AND classification IN ('ci_execution','ci_queue','ci_wait')
        GROUP BY classification ORDER BY classification") == $'ci_execution|8000\nci_queue|1000\nci_wait|1000' ]]
[[ $(db "SELECT span.evidence_id, time.operation, time.end_ms-time.start_ms
        FROM plow_read.span_operation_time time
        JOIN plow_read.thread_trace_spans span ON (span.thread_key,span.id) = (time.thread_key,time.span_id)
        WHERE time.thread_key = 'fixture:compound-command' AND time.estimated
        ORDER BY time.start_ms") == $'call-compound|git switch|71\ncall-compound|sed|71\ncall-compound|cat|35\ncall-compound|head|35\ncall-compound-launch|git checkout|84\ncall-compound-launch|sed|83\ncall-compound-launch|cat|42\ncall-compound-launch|head|41' ]]
[[ $(db "SELECT classification, end_ms-start_ms FROM plow_read.span_operation_time
        WHERE thread_key = 'fixture:render-process' AND investigation = 'Guarded push'
        ORDER BY start_ms") == $'command_execution|1000\nprocess_wait|3000' ]]
[[ $(db "SELECT investigation, sum(end_ms-start_ms) FROM plow_read.span_operation_time
        WHERE thread_key = 'fixture:process-observer' AND investigation IS NOT NULL
        GROUP BY investigation ORDER BY investigation") == $'CI job · Verify main|1000\nRollout and Viewer verification|4000\nVerify source|7000' ]]
