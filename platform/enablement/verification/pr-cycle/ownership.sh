jq --argjson cutoff "$cycle_cutoff" '
  [.streams[].values[] | . as [$at,$line] | ($line|fromjson) |
    select(.kind=="t3_pr_link" and .repository=="fixture/cycles" and (.prNumber=="10" or .prNumber=="11") and .observedMs <= $cutoff) |
    [$at, (. + {linkSource:"created"} | tojson)],
    [$at, (. + {kind:"codex_pr_link",eventId:(.eventId+"-other"), threadId:"codex:fixture:other-owner",
      linkSource:(if .prNumber=="10" then "agent" else "created" end)} | tojson)]
  ] | group_by(.[1] | fromjson | .kind) | {streams:map({
    stream:{plow_source:(if (.[0][1] | fromjson | .kind)=="codex_pr_link" then "codex_history" else "t3_history" end),
      fixture:"pr-ownership"},values:.})}
' "$job/pr-delivery-cycle-evidence.json" > "$job/pr-ownership.json"
loki_http loki/api/v1/push --json @"$job/pr-ownership.json"
# These publications follow the overlap fixture and precede the completion recovery fixture.
ownership_cutoff=$((cycle_cutoff + 5))
native_cutoff=$((ownership_cutoff + 1))
ownership_request=$(jq -nc --argjson cutoff "$ownership_cutoff" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$ownership_request" delivery-cycle-ownership > "$job/pr-ownership-receipt.json"
owners=$(postgres "SELECT pr_number,status,coalesce(thread_key,'') FROM plow_read.repository_pr_cycle_samples
  WHERE repository='fixture/cycles' AND pr_number IN ('10','11') ORDER BY pr_number")
[[ $owners == $'10|measured|fixture:cycle-10\n11|ambiguous|' ]]

# Keep native usage in PR history and outside the subsequent 24-hour spend fixture.
native_history_anchor=$((rolling_cutoff - 172800000))
jq -nc --argjson cutoff "$native_cutoff" --argjson anchor "$native_history_anchor" '
  def timed($at; $row):
    [($at|tostring)+"000000",($row+{timestampMs:$at,observedMs:$at,revisionMs:$at}|tojson)];
  def turn($session; $id; $at; $start; $end; $phase):
    timed($at;{kind:"codex_turn",scope:"fixture",sessionId:$session,turnId:$id,
      rootTurnId:$id,threadKey:("codex:fixture:"+$session),phase:$phase,
      eventId:("native-"+$id+"-"+$phase),startedSeconds:($start/1000|floor),completedSeconds:$end});
  def turns($session; $id; $start; $end):
    turn($session;$id;$start;$start;null;"started"),turn($session;$id;$end;$start;($end/1000|floor);"completed");
  def usage($session; $at; $id; $total):
    timed($at;{kind:"token_count",sessionId:$session,eventId:($session+"-"+$id),provider:"openai",
      model:"gpt-6.2-sol",lastIncludesReasoning:true,cumulative:{total_tokens:$total},
      last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,
        output_tokens:25,reasoning_output_tokens:18,total_tokens:150}});
  ($anchor-60000) as $merge |
  ($merge-40000+123) as $start | ($merge+1000+456) as $end |
  {streams:[
    {stream:{plow_source:"github_history",fixture:"codex-pr-ownership"},
     values:[range(1;6) | tostring as $number | timed($merge;{
       kind:"github_pr",repository:"fixture/codex-links",prNumber:$number,eventId:("native-merge-"+$number),
       status:"merged",openedMs:($merge-30000),mergedMs:$merge})]},
    {stream:{plow_source:"codex_history",fixture:"codex-pr-ownership"},
     values:[timed($merge-30000;{kind:"codex_pr_link",repository:"fixture/codex-links",prNumber:"1",
       eventId:"native-link-1",threadId:"codex:fixture:native-session",linkSource:"created"}),
       (timed($merge-30000;{kind:"codex_pr_link",repository:"fixture/codex-links",prNumber:"3",
       eventId:"native-link-3",threadId:"codex:fixture:future-session",linkSource:"created"})
         | .[1] |= (fromjson | .observedMs = $cutoff+5000 | tojson)),
       (["measured-session","gap-session"] | to_entries[] | .value as $session | (.key+4|tostring) as $pr |
         timed($merge-30000;{kind:"codex_pr_link",repository:"fixture/codex-links",prNumber:$pr,
           eventId:("native-link-"+$pr),threadId:("codex:fixture:"+$session),sessionId:$session,linkSource:"created"}),
         usage($session;$start-100;"usage-baseline";150),usage($session;$start+5000;"usage-before";300),
         usage($session;$merge-10000;"usage-after";450)),
       turns("measured-session";"measured-turn";$start;$end),
       turns("gap-session";"gap-first-turn";$start;$merge-32000),
       turns("gap-session";"gap-second-turn";$merge-27000;$end)] | sort_by(.[0])}
  ]}' > "$job/pr-codex-ownership.json"
loki_http loki/api/v1/push --json @"$job/pr-codex-ownership.json"
native_request=$(jq -nc --argjson cutoff "$native_cutoff" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$native_request" delivery-cycle-codex-ownership > "$job/pr-codex-ownership-receipt.json"
native_owners=$(postgres "SELECT pr_number,status,coalesce(thread_key,'') FROM plow_read.repository_pr_cycle_samples
  WHERE repository='fixture/codex-links' ORDER BY pr_number")
[[ $native_owners == $'1|missing-start|codex:fixture:native-session\n2|unlinked|\n3|unlinked|\n4|measured|codex:fixture:measured-session\n5|partial-human-wait|codex:fixture:gap-session' ]]
native_timing=$(postgres "SELECT elapsed_ms,before_open_adjusted_ms,after_open_adjusted_ms,spend_status,
  estimated_usd_nano,priced_requests,observed_before_open_usd_nano,observed_after_open_usd_nano
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/codex-links' AND pr_number='4'")
[[ $native_timing == '39877|9877|30000|measured|620000|2|310000|310000' ]]
gap_timing=$(postgres "SELECT elapsed_ms,human_wait_ms,adjusted_elapsed_ms,before_open_adjusted_ms,after_open_adjusted_ms,
  spend_status,estimated_usd_nano,priced_requests
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/codex-links' AND pr_number='5'")
[[ $gap_timing == '39877|||||measured|620000|2' ]]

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
