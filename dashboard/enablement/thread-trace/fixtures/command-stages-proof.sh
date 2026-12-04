jq '.queries[0].rawSql |= gsub("Rust test"; "Compound shell invocation")' \
  "$job/operation-spans-scale-query.json" > "$job/command-stages-query.json"
api --json @"$job/command-stages-query.json" "$origin/api/ds/query" > "$job/command-stages-result.json"
jq -e '
  .results.A.frames[0].data.values | transpose |
  map(select(.[7] == "fixture:compound-command") | .[2:6]) as $rows |
  if $rows == [["1. git switch -c fixture\n2. sed -n \u00272,4p\u0027 notes.md\n3. cat notes.md → head -15", null, 212, 0.00031]]
  then true else error("Expected one priced compound span, got " + ($rows|tojson)) end
' "$job/command-stages-result.json" > /dev/null
jq --arg from "$start" --arg to "$cutoff" --arg repository "'fixture/compound-operations'" --arg preceding "'50'" '
  {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==12) | .targets[0] |
    .rawSql |= (split("${repository:sqlstring}") | join($repository)
      | split("${preceding:sqlstring}") | join($preceding))]}
' "$job/time-tokens-dashboard.json" > "$job/compound-operation-ranking-query.json"
api --json @"$job/compound-operation-ranking-query.json" "$origin/api/ds/query" > "$job/compound-operation-ranking-result.json"
jq -e '
  .results.A.frames[0].data.values | transpose |
  any(.[]; .[:4] == ["Poll · Git checkout → sed → cat | head", 1400, 1, 1] and .[10] == 0)
  and (map(select(.[10] > 0) | [.[0], .[1], .[2], .[10]]) | sort) ==
  [["Git checkout",155,2,155], ["cat",77,2,77], ["head",76,2,76], ["sed",154,2,154]]
' "$job/compound-operation-ranking-result.json" > /dev/null
jq '.queries[0].rawSql |= gsub("Rust test"; "Git checkout")' \
  "$job/operation-spans-scale-query.json" > "$job/compound-time-spans-query.json"
api --json @"$job/compound-time-spans-query.json" "$origin/api/ds/query" > "$job/compound-time-spans-result.json"
jq -se '
  def compound: .results.A.frames[0].data.values | transpose |
    map(select(.[7] == "fixture:compound-command"));
  (.[1] | compound) as $time | (.[0] | compound) as $spend |
  ($time | map([.[3], .[4], .[5], .[12]])) == [[84, 250, null, 84], [71, 212, null, 71]]
  and $time[1][10] == $spend[0][10]
' "$job/command-stages-result.json" "$job/compound-time-spans-result.json" > /dev/null
