plant_counts=$(postgres "SELECT preceding,recent->>'prs',prior->>'prs',quality_bps
  FROM plow_read.repository_plant_cohorts WHERE repository='fixture/merge-count' ORDER BY preceding")
[[ $plant_counts == $'100|10|100|0\n50|10|50|0\n500|10|500|0\nall|10|502|0' ]]
phase_trend=$(postgres "SELECT preceding,jsonb_array_length(recent->'phaseTrend'),
   recent #>> '{phaseTrend,0,cohort,prs}',
   recent #>> '{phaseTrend,-1,cohort,prs}',
   recent #>> '{phaseTrend,0,cohort,timeBefore,count}',
   (recent #>> '{phaseTrend,0,mergedMs}')::bigint > (recent #>> '{phaseTrend,-1,mergedMs}')::bigint
 FROM plow_read.repository_plant_cohorts WHERE repository='fixture/merge-count' ORDER BY preceding")
[[ $phase_trend == $'100|101|10|10|0|t\n50|51|10|10|0|t\n500|501|10|10|0|t\nall|503|10|10|0|t' ]]
