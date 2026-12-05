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


verify_repository_rename() {
  jq '
    def replacement: if . == "10" then "95" else "96" end;
    .streams | map(select(.stream.plow_source != "codex_history") |
      .stream.fixture = "repository-rename" |
      .values |= [ .[] | . as [$at,$line] | ($line | fromjson) |
        select((.repository == "fixture/cycles" and (.prNumber == "10" or .prNumber == "11"))
          or (.kind == "t3_activity_run" and (.threadKey == "fixture:cycle-10" or .threadKey == "fixture:cycle-11"))) |
        .eventId += "-renamed" |
        if .kind == "github_pr" then .repository = "tryapparent/plow" | .prNumber |= replacement
        elif .kind == "t3_pr_link" then
          .repository = "tryapparent/barnacles" | .prNumber |= replacement | .threadId += "-renamed"
        else .threadKey += "-renamed" | .run.id += "-renamed" | .run.sessionId += "-renamed"
        end | [$at, tojson]
      ]) | {streams:.}
  ' "$job/pr-delivery-cycle-evidence.json" > "$job/pr-repository-rename.json"
  loki_http loki/api/v1/push --json @"$job/pr-repository-rename.json"
  rename_request=$(jq -nc --argjson cutoff "$((cycle_cutoff + 11))" '{cutoffMs:$cutoff}')
  invoke PlowCycleTime/cycleTime "$rename_request" delivery-cycle-repository-rename > "$job/pr-repository-rename-receipt.json"
  renamed=$(postgres "SELECT pr_number,status,coalesce(thread_key,'') FROM plow_read.repository_pr_cycle_samples
    WHERE repository='tryapparent/plow' AND pr_number IN ('95','96') ORDER BY pr_number")
  [[ $renamed == $'95|measured|fixture:cycle-10-renamed\n96|unlinked|' ]]
}
