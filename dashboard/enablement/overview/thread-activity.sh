sql <<SQL > /dev/null
INSERT INTO plow_read.overview_active_threads VALUES
  (61, 'fixture-ended', 'Finished thread', 'running', now() - interval '3 hours');
INSERT INTO plow_read.thread_critical_path VALUES
  ('fixture-ended', 'unlabeled', $((critical_cutoff-60000)), $((critical_cutoff-30000))),
  ('fixture-untitled', 'unlabeled', $((critical_cutoff-160000)), $((critical_cutoff-120000)));
SQL
overview_query plow-overview 13 overview-threads | jq -e --argjson cutoff "$critical_cutoff" '
  .["Thread key"] == ["fixture-b","fixture-b","fixture-b","fixture-ended","fixture-a","fixture-a","fixture-a","fixture-untitled","fixture-missing","fixture-unknown"]
  and .Thread[3] == "Finished thread" and .Thread[7] == "fixture-untitled"
  and (.Thread[8] | endswith("No path data")) and (.Thread[9] | endswith("Status unknown"))
  and .Classification == ["model_call","command_execution","unlabeled","unlabeled","model_call","human_wait","unlabeled","unlabeled",null,null]
  and .Minutes[0:7] == [1,1,2,0.5,2,2,1]
  and .time[4] == ($cutoff-360000) and .timeend[2] == $cutoff
  and .time[8:] == .timeend[8:]
' > /dev/null
overview_query plow-overview 13 overview-threads-clipped 63 "" "$((critical_cutoff-210000))" "$((critical_cutoff-90000))" |
  jq -e --argjson cutoff "$critical_cutoff" '
    .["Thread key"] == ["fixture-a","fixture-a","fixture-b","fixture-b","fixture-b","fixture-untitled"]
    and .Minutes[0:5] == [1.5,0.5,0.5,1,0.5]
    and .time[0] == ($cutoff-210000) and .time[2] == ($cutoff-210000)
    and .timeend[1] == ($cutoff-90000) and .timeend[4] == ($cutoff-90000)
  ' > /dev/null
overview_query plow-overview 13 overview-threads-empty 63 "" "$((critical_cutoff-480000))" "$((critical_cutoff-360000))" |
  jq -e 'length == 0' > /dev/null
sql -c "DELETE FROM plow_read.thread_critical_path WHERE thread_key IN ('fixture-ended', 'fixture-untitled');
  DELETE FROM plow_read.overview_active_threads WHERE thread_key = 'fixture-ended'" > /dev/null
sql <<SQL > /dev/null
INSERT INTO plow_read.thread_critical_path
SELECT 'fixture-a', classification, $critical_cutoff + start_ms, $critical_cutoff + end_ms
FROM (VALUES
  ('human_wait', -800000, -710000),
  ('command_execution', -710000, -690000),
  ('model_call', -690000, -670000),
  ('tool_call', -670000, -650000),
  ('model_call', -650000, -630000),
  ('unlabeled', -630000, -610000),
  ('tool_call', -600000, -580000),
  ('command_execution', -580000, -560000)
) AS fixture(classification,start_ms,end_ms);
SQL
overview_query plow-overview 13 grouped 63 "" "$((critical_cutoff-800000))" "$((critical_cutoff-550000))" 10000 |
  jq -e --argjson cutoff "$critical_cutoff" '
    .Classification == ["human_wait","model_call","tool_call"]
    and .time == [($cutoff-800000),($cutoff-710000),($cutoff-600000)]
    and .timeend == [($cutoff-710000),($cutoff-610000),($cutoff-560000)]
    and (.["Activity breakdown"][1] | startswith("model_call 40.000s"))
  ' > /dev/null
overview_query plow-overview 13 zoomed 63 "" "$((critical_cutoff-800000))" "$((critical_cutoff-550000))" 1000 |
  jq -e '.Classification == ["human_wait","command_execution","model_call","tool_call","model_call","unlabeled","tool_call","command_execution"]' > /dev/null
sql -c "DELETE FROM plow_read.thread_critical_path WHERE start_ms < $((critical_cutoff-500000))" > /dev/null
