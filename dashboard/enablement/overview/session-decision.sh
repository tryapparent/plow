for migration in 005-thread-traces 006-thread-tool-metadata 007-thread-span-classification 008-thread-critical-path \
  pr-cycle-time/037-repository-plant-cohorts \
  thread/010-thread-trace-diagnostics thread-trace/024-thread-run-spend \
  thread-trace/029-thread-timing-gaps thread-trace/031-span-operations thread/041-thread-timing-gap-windows; do
  sql < "load/postgres/migrations/$migration.sql" >> "$job/seed.log"
done

sql >> "$job/seed.log" <<'SQL'
INSERT INTO plow_load.thread_trace_publication
  (window_start_ms, cutoff_ms, partial, ci_partial, unlinked_codex, digest, diagnostics)
VALUES
  (1796162400000,1796335200000,false,false,0,'synthetic',
   '{"inputAvailable":true,"revisionConflicts":0,"inputGaps":[]}');
INSERT INTO plow_load.thread_trace_threads (thread_key, unknown) VALUES
  ('fixture:wait-a',0),('fixture:wait-b',0),('fixture:quiet-a',0),('fixture:quiet-b',0),('fixture:gap',2);
INSERT INTO plow_load.thread_trace_spans
  (thread_key,id,parent,name,source,evidence_id,status,start_ms,end_ms,url)
SELECT thread_key,'run:test','','Agent run',
       CASE WHEN thread_key = 'fixture:gap' THEN 't3_history' ELSE 'codex_history' END,
       '','completed',1796331600000,1796333200000,''
FROM plow_load.thread_trace_threads;
UPDATE plow_load.thread_trace_threads
SET unknown = 1, timing_gap_windows = '[{"fromMs":1796334000000,"toMs":0}]'
WHERE thread_key = 'fixture:quiet-a';
INSERT INTO plow_load.thread_trace_spans
  (thread_key,id,parent,name,source,evidence_id,status,start_ms,end_ms,url)
VALUES
  ('fixture:wait-a','wait:a','run:test','Waiting for CI','transform','','completed',1796331700000,1796332060000,'https://github.com/example/app/pull/1'),
  ('fixture:wait-b','wait:b','run:test','Waiting for CI','transform','','completed',1796331700000,1796332060000,'https://github.com/example/app/pull/2');
INSERT INTO plow_load.thread_critical_path (thread_key,classification,start_ms,end_ms)
SELECT thread_key,'tool_call',1796331600000,1796331700000 FROM plow_load.thread_trace_threads;
INSERT INTO plow_load.thread_critical_path (thread_key,classification,start_ms,end_ms,span_id)
SELECT thread_key,'ci_wait',start_ms,end_ms,id FROM plow_load.thread_trace_spans WHERE id LIKE 'wait:%';
UPDATE plow_load.pr_cycle_time SET delivery_cycle = delivery_cycle || '{
  "samples":[
    {"repository":"example/app","threadKey":"fixture:quiet-a","prNumber":"3","mergedMs":1796333100000},
    {"repository":"example/app","threadKey":"fixture:quiet-b","prNumber":"4","mergedMs":1796333100000},
    {"repository":"example/other","threadKey":"fixture:gap","prNumber":"5","mergedMs":1796333100000}
  ]}'::jsonb;
SQL

decision() {
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp bash dashboard/enablement/verify.sh --mcp-session-decision \
    "/api/plow/session-decision?from=${SESSION_START:-1796331500000}&to=${SESSION_END:-1796335200000}&repository=example%2Fapp&$1" \
    -p "$project" -f "$job/compose.yaml" | tee "$job/session-decision-$2.json"
}

decision 'thread=fixture%3Await-a&thread=fixture%3Await-b' plow | jq -e '
  .choice == "plow" and .usable == 2 and .ci_wait_ms == 720000 and .wait_sessions == 2
  and .pr_wait_receipts == ["https://github.com/example/app/pull/2","https://github.com/example/app/pull/1"]
  and (.sessions | all(.waterfall_url and .spend[0].estimated_usd_nano == null))
' > /dev/null

SESSION_END=1796334000000 decision 'thread=fixture%3Aquiet-a&thread=fixture%3Aquiet-b' plant | jq -e '
  .choice == "plant" and .usable == 2 and .delivered == 2 and .ci_wait_ms == 0
  and .sessions[0].unknown_timing_in_trace == 1
  and .sessions[0].merges[0].url == "https://github.com/example/app/pull/3"
' > /dev/null

decision 'thread=fixture%3Aquiet-a&thread=fixture%3Aquiet-b' overlapping-gap | jq -e '
  .choice == "abstain" and .observed == 2 and .usable == 1 and .coverage.complete
' > /dev/null

sql -c "UPDATE plow_load.thread_trace_threads SET timing_gap_windows = NULL WHERE thread_key = 'fixture:quiet-a'" > /dev/null
SESSION_END=1796334000000 decision 'thread=fixture%3Aquiet-a&thread=fixture%3Aquiet-b' legacy-gap | jq -e '
  .choice == "abstain" and .observed == 2 and .usable == 1
' > /dev/null

decision 'thread=fixture%3Ano-history' empty | jq -e '
  .choice == "abstain" and .observed == 0 and .repository == "example/app"
  and .sessions[0].scope_status == "no_matching_run"
' > /dev/null

SESSION_START=1796331650000 decision 'thread=fixture%3Await-a&thread=fixture%3Await-b' partial | jq -e '
  .choice == "abstain" and .observed == 2 and .usable == 0 and .ci_wait_ms == 720000
' > /dev/null

decision 'thread=fixture%3Agap&thread=fixture%3Await-a' scope | jq -e '
  .choice == "abstain" and .observed == 1 and
  (.sessions[0] | .scope_status == "repository_scope_conflict" and .runs == null and .merges == [])
' > /dev/null

set_repository_score() {
  sql -c "UPDATE plow_load.pr_cycle_time SET delivery_cycle = delivery_cycle || jsonb_build_object(
    'plant', jsonb_build_array(
      jsonb_build_object('repository','example/app','preceding','50','plantBps',$1,'qualityBps',$2),
      jsonb_build_object('repository','example/app','preceding','all','plantBps',4415,'qualityBps',7096)))" > /dev/null
}

set_repository_score 4999 7499
SESSION_START=1796331650000 decision 'thread=fixture%3Await-a&thread=fixture%3Await-b' coverage-recovery | jq -e '
  .choice == "plow" and .decision_basis == "repository_coverage" and .usable == 0
  and .repository_score == {plant_bps:4999, quality_bps:7499, cutoff_ms:1796335200000, preceding:"50"}
' > /dev/null
SESSION_END=1796334000000 decision 'thread=fixture%3Await-a&thread=fixture%3Await-b' measured | jq -e '
  .choice == "plow" and .decision_basis == "session_evidence" and .usable == 2
' > /dev/null

for scores in '5000 7499' '4999 7500'; do
  read -r plant quality <<< "$scores"
  set_repository_score "$plant" "$quality"
  decision 'thread=fixture%3Ano-history' "boundary-$plant-$quality" | jq -e '
    .choice == "abstain" and .decision_basis == "session_evidence"
  ' > /dev/null
done

decision 'thread=fixture%3Ano-history&preceding=all' wider-cohort | jq -e '
  .choice == "plow" and .decision_basis == "repository_coverage"
  and .repository_score == {plant_bps:4415, quality_bps:7096, cutoff_ms:1796335200000, preceding:"all"}
' > /dev/null

printf '%s\n' invalid-fixture-token > "$job/invalid-mcp-token"
chmod 444 "$job/invalid-mcp-token"
PLOW_MCP_TOKEN_FILE="$job/invalid-mcp-token" PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp \
  node dashboard/enablement/grafana-mcp.ts --auth-failure -p "$project" -f "$job/compose.yaml"
printf 'Grafana MCP session decision verified measured choices, abstention, provisional coverage recovery and Viewer errors.\n'
