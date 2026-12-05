plant_counts=$(postgres "SELECT preceding,recent->>'prs',prior->>'prs',quality_bps
  FROM plow_read.repository_plant_cohorts WHERE repository='fixture/merge-count' ORDER BY preceding")
[[ $plant_counts == $'100|10|100|0\n50|10|50|0\n500|10|500|0\nall|10|502|0' ]]
phase_trend=$(postgres "SELECT jsonb_array_length(recent->'phaseTrend'),
   recent #>> '{phaseTrend,0,cohort,prs}', recent #>> '{phaseTrend,10,cohort,prs}',
   recent #>> '{phaseTrend,0,cohort,timeBefore,count}',
   (recent #>> '{phaseTrend,0,mergedMs}')::bigint > (recent #>> '{phaseTrend,10,mergedMs}')::bigint
 FROM plow_read.repository_plant WHERE repository='fixture/merge-count'")
[[ $phase_trend == '11|10|10|0|t' ]]
