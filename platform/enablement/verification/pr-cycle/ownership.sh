jq --argjson cutoff "$cycle_cutoff" '
  [.streams[].values[] | . as [$at,$line] | ($line|fromjson) |
    select(.kind=="t3_pr_link" and .repository=="fixture/cycles" and (.prNumber=="10" or .prNumber=="11") and .observedMs <= $cutoff) |
    [$at, (. + {linkSource:"created"} | tojson)],
    [$at, (. + {eventId:(.eventId+"-other"), threadId:"fixture:other-owner",
      linkSource:(if .prNumber=="10" then "agent" else "created" end)} | tojson)]
  ] | {streams:[{stream:{plow_source:"t3_history",fixture:"pr-ownership"},values:.}]}
' "$job/pr-delivery-cycle-evidence.json" > "$job/pr-ownership.json"
loki_http loki/api/v1/push --json @"$job/pr-ownership.json"
ownership_request=$(jq -nc --argjson cutoff "$((cycle_cutoff + 8))" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$ownership_request" delivery-cycle-ownership > "$job/pr-ownership-receipt.json"
owners=$(postgres "SELECT pr_number,status,coalesce(thread_key,'') FROM plow_read.repository_pr_cycle_samples
  WHERE repository='fixture/cycles' AND pr_number IN ('10','11') ORDER BY pr_number")
[[ $owners == $'10|measured|fixture:cycle-10\n11|ambiguous|' ]]
