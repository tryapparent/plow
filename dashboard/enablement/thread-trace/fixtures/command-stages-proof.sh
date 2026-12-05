jq '.queries[0].rawSql |= gsub("Rust test"; "Compound shell invocation")' \
  "$job/operation-spans-scale-query.json" > "$job/command-stages-query.json"
api --json @"$job/command-stages-query.json" "$origin/api/ds/query" > "$job/command-stages-result.json"
jq -e '
  .results.A.frames[0].data.values | transpose |
  map(select(.[7] == "fixture:compound-command") | .[2:6]) as $rows |
  if $rows == [["1. git switch\n2. sed\n3. cat → head", null, 212, 0.00031]]
  then true else error("Expected one priced compound span, got " + ($rows|tojson)) end
' "$job/command-stages-result.json" > /dev/null
jq --arg from "$start" --arg to "$cutoff" --arg repository "'fixture/compound-operations'" --arg preceding "'50'" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==12 or .id==31) | .id as $panel | .targets[] |
    .refId += ($panel|tostring) |
    .rawSql |= (split("${repository:sqlstring}") | join($repository)
      | split("${preceding:sqlstring}") | join($preceding))]}
' "$job/time-tokens-dashboard.json" > "$job/compound-operation-ranking-query.json"
api --json @"$job/compound-operation-ranking-query.json" "$origin/api/ds/query" > "$job/compound-operation-ranking-result.json"
jq -e '
  (.results.A12.frames[0].data.values | transpose) as $ranking |
  ($ranking | map([.[0], .[1], .[2], .[10]]) | sort) ==
  [["cat",77,2,77], ["git checkout",84,1,84], ["git status",170,1,0],
   ["git switch",71,1,71], ["head",76,2,76], ["sed",154,2,154]]
  and ($ranking | all(.[]; (.[11] | test("^[0-9a-f]{16}$")) and .[13]-.[12] >= 1000))
  and ($ranking | map(select(.[0] == "git switch" or .[0] == "git status") | .[14:16])) ==
    [["0% estimated", "Spans 1 · PRs 1"], ["100% estimated", "Spans 1 · PRs 1"]]
  and (.results.A31.frames[0].data.values | transpose |
       map([.[0], (.[1] * 1000000000 | round), .[2]]) | sort) ==
      [["cat",51667,1], ["git switch",103333,1], ["head",51667,1], ["sed",103333,1]]
  and ((.results.B12.frames[0].data.values | transpose) as $tiles |
    ($tiles | length) == 6 and ($tiles | map(.[1]) | add) == ($ranking | map(.[1]) | add)
    and ($tiles | map(select(.[0] == "Other") | .[0:2])) == [["Other",71]])
  and (.results.B31.frames[0].data.values[0] | length) == 4
  and (.results.B31.frames[0].data.values[0] | index("Other")) == null
' "$job/compound-operation-ranking-result.json" > /dev/null
[[ $(db "SELECT sum(amount) = 6368
  FROM plow_read.pr_overview_operations('fixture/compound-operations', '50', 'investigation_missing')") == t ]]
jq '.queries[0].rawSql |= gsub("Rust test"; "git switch")' \
  "$job/operation-spans-scale-query.json" > "$job/compound-time-spans-query.json"
api --json @"$job/compound-time-spans-query.json" "$origin/api/ds/query" > "$job/compound-time-spans-result.json"
jq -se '
  def compound: .results.A.frames[0].data.values | transpose |
    map(select(.[7] == "fixture:compound-command"));
  (.[1] | compound) as $time | (.[0] | compound) as $spend |
  ($time | map([.[3], .[4], .[5], .[12]])) == [[71, 212, 0.000103333, 71]]
  and $time[0][10] == $spend[0][10]
' "$job/command-stages-result.json" "$job/compound-time-spans-result.json" > /dev/null
