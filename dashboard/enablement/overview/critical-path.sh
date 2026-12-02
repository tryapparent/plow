critical_cutoff=$(sql -c 'SELECT cutoff_ms FROM plow_read.thread_trace_publication')
trace_start=$(sql -c 'SELECT window_start_ms FROM plow_read.thread_trace_publication')
critical_start=$((critical_cutoff-360000))
overview_query plow-overview 12 overview-critical-path 63 "" "$critical_start" "$critical_cutoff" |
  jq -e --argjson start "$critical_start" --argjson end "$critical_cutoff" '
  .Activity == ["Model call","unlabeled","Command execution"]
  and .["Elapsed time"] == [180000,180000,60000]
  and (.["Share of elapsed time"] | map(. * 1000 | round)) == [429,429,143]
  and ._color == [0,1,1]
  and .Coverage == ["Complete","Complete","Complete"]
  and (.["Effective from (UTC)"] | unique) == [$start]
  and (.["Effective to (UTC)"] | unique) == [$end]
  and .["Affected threads"] == [2,2,1]
  and .["Top contributor thread"] == ["fixture-a","fixture-b","fixture-b"]
  and .["Top contributor elapsed time"] == [120000,120000,60000]
  and .["Trace lookup from (UTC)"] == [$start,$end-120000,$end-180000]
  and .["Trace lookup to (UTC)"] == [$end-240000,$end,$end-120000]
  and .["Activity class"] == ["model_call","unlabeled","command_execution"]
  and (.["Timing basis"][0] | contains("harness overhead"))
  and (.["Timing basis"][1] | contains("no activity classification"))
' > /dev/null
requested_end=$((critical_cutoff+60000))
requested_start=$((requested_end-604800000))
overview_query plow-overview 12 overview-critical-path-wide 63 "" "$requested_start" "$requested_end" |
  jq -e --argjson from "$requested_start" --argjson to "$requested_end" --argjson start "$trace_start" --argjson end "$critical_cutoff" '
    .["Elapsed time"] == [180000,180000,60000]
    and (.["Requested from (UTC)"] | unique) == [$from]
    and (.["Requested to (UTC)"] | unique) == [$to]
    and (.["Effective from (UTC)"] | unique) == [$start]
    and (.["Effective to (UTC)"] | unique) == [$end]
    and (.["Trace cutoff (UTC)"] | unique) == [$end]
    and (.Coverage | unique) == ["Partial"]
  ' > /dev/null
sql -c 'UPDATE plow_read.thread_trace_publication SET ci_partial = true, unlinked_codex = 3' > /dev/null
overview_query plow-overview 12 overview-critical-path-source-gap 63 "" "$critical_start" "$critical_cutoff" |
  jq -e '(.Coverage | unique) == ["Partial"] and (.["CI source partial"] | unique) == [true]
    and (.["Trace source partial"] | unique) == [false] and (.["Unlinked Codex records"] | unique) == [3]' > /dev/null
sql -c 'UPDATE plow_read.thread_trace_publication SET ci_partial = false, unlinked_codex = 0' > /dev/null
critical_clipped_start=$((critical_cutoff-210000))
critical_clipped_end=$((critical_cutoff-30000))
overview_query plow-overview 12 overview-critical-path-clipped 63 "" "$critical_clipped_start" "$critical_clipped_end" |
  jq -e --argjson start "$critical_clipped_start" --argjson end "$critical_clipped_end" '
  .Activity == ["unlabeled","Command execution","Model call"]
  and .["Elapsed time"] == [150000,60000,30000]
  and (.["Share of elapsed time"] | map(. * 1000 | round)) == [625,250,125]
  and .["Affected threads"] == [2,1,1]
  and .["Top contributor thread"] == ["fixture-b","fixture-b","fixture-b"]
  and .["Top contributor elapsed time"] == [90000,60000,30000]
  and .["Trace lookup from (UTC)"][2] == $start
  and .["Trace lookup to (UTC)"][0] == $end
' > /dev/null
overview_query plow-overview 11 overview-share 63 "" "$critical_start" "$critical_cutoff" |
  jq -e --argjson end "$critical_cutoff" --slurpfile tiles "$job/overview-critical-path.json" '
    .Time[-1] == $end and (.Time | length) == 120
    and .["Model call share"][0] == 1
    and ([.Time, .["Model call share"]] | transpose | any(. == [$end-120000, 0.75]))
    and .["Model call share"][-1] == $tiles[0].results.A.frames[0].data.values[2][0]
  ' > /dev/null
overview_query plow-overview 11 overview-share-clipped 63 "" "$critical_clipped_start" "$critical_clipped_end" |
  jq -e --argjson end "$critical_clipped_end" --slurpfile tiles "$job/overview-critical-path-clipped.json" '
    .Time[-1] == $end
    and .["Model call share"][-1] == $tiles[0].results.A.frames[0].data.values[2][2]
  ' > /dev/null
overview_query plow-overview 11 overview-share-zero 63 "" "$((critical_cutoff-179000))" "$critical_cutoff" |
  jq -e '(.["Model call share"] | length) > 0 and all(.["Model call share"][]; . == 0)' > /dev/null
overview_query plow-overview 11 overview-share-sparse 63 "" "$((critical_cutoff-86400000))" "$critical_cutoff" |
  jq -e --slurpfile full "$job/overview-share.json" '.Time == $full[0].results.A.frames[0].data.values[0]
    and .["Model call share"] == $full[0].results.A.frames[0].data.values[1]' > /dev/null
overview_query plow-overview 11 overview-share-empty 63 "" "$critical_cutoff" "$((critical_cutoff+60000))" |
  jq -e '(.["Model call share"] | length) == 0' > /dev/null
overview_query plow-overview 12 overview-critical-path-empty 63 "" "$critical_cutoff" "$((critical_cutoff+60000))" |
  jq -e '.Activity == [null] and .["Elapsed time"] == [null] and .Coverage == ["Outside trace window"]
    and .["Effective from (UTC)"] == [null] and .["Effective to (UTC)"] == [null]' > /dev/null
overview_query plow-overview 12 overview-critical-path-quiet 63 "" "$trace_start" "$((trace_start+60000))" |
  jq -e '.Activity == [null] and .Coverage == ["Complete"] and .["Affected threads"] == [null]
    and .["Top contributor thread"] == [null] and .["Trace lookup to (UTC)"] == [null]
    and .["Activity class"] == [null] and .["Timing basis"] == [null]' > /dev/null
sql -c "INSERT INTO plow_read.thread_critical_path
  SELECT thread_key, 'process_wait', cutoff_ms + started, cutoff_ms + ended
  FROM plow_read.thread_trace_publication CROSS JOIN (VALUES
    ('fixture-c', -360000, -315000), ('fixture-c', -270000, -225000),
    ('fixture-d', -350000, -275000)
  ) AS fixture(thread_key, started, ended)" > /dev/null
overview_query plow-overview 12 overview-critical-path-repeat 63 "" "$critical_start" "$critical_cutoff" |
  jq -e --argjson start "$critical_start" '
    . as $frame | (.Activity | index("Waiting for process output")) as $i |
    $frame["Affected threads"][$i] == 2 and $frame["Elapsed time"][$i] == 165000
    and $frame["Top contributor thread"][$i] == "fixture-c"
    and $frame["Top contributor elapsed time"][$i] == 90000
    and $frame["Trace lookup from (UTC)"][$i] == $start' > /dev/null
sql -c "DELETE FROM plow_read.thread_critical_path WHERE classification = 'process_wait'" > /dev/null
sql -c "INSERT INTO plow_read.thread_critical_path
  SELECT 'fixture-e', 'scheduled_wait', cutoff_ms - 360000, cutoff_ms
  FROM plow_read.thread_trace_publication" > /dev/null
overview_query plow-overview 12 overview-critical-path-schedule 63 "" "$critical_start" "$critical_cutoff" |
  jq -e '.Activity == ["Model call","unlabeled","Command execution"]
    and .["Elapsed time"] == [180000,180000,60000]
    and (.["Share of elapsed time"] | map(. * 1000 | round)) == [429,429,143]' > /dev/null
overview_query plow-overview 11 overview-share-schedule 63 "" "$critical_start" "$critical_cutoff" |
  jq -e --slurpfile baseline "$job/overview-share.json" '
    [.Time,.["Model call share"]] == $baseline[0].results.A.frames[0].data.values' > /dev/null
sql -c "DELETE FROM plow_read.thread_critical_path WHERE classification = 'scheduled_wait'" > /dev/null
