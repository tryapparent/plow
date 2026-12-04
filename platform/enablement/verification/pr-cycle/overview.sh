overview_counts=$(postgres "SELECT size, count(pr.*), min(pr.merge_rank), max(pr.merge_rank)
  FROM (VALUES ('50'), ('100'), ('500'), ('all')) sizes(size)
  CROSS JOIN LATERAL plow_read.pr_overview('fixture/merge-count', size) pr
  GROUP BY size ORDER BY size")
[[ $overview_counts == $'100|110|1|110\n50|60|1|60\n500|510|1|510\nall|512|1|512' ]]
overview_clocks=$(postgres "SELECT pr_number, open_to_merge_ms, merge_gap_ms, merged_ms-scope_start_ms
  FROM plow_read.pr_overview('fixture/cycles', '50') WHERE merge_rank = 1")
[[ $overview_clocks == '11|90000|3600000|480000' ]]
