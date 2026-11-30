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
