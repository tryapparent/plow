jq '
  def for_sequence:
    if .kind == "github_pr" then .repository = "fixture/sequence" | .eventId += "-sequence"
    elif .kind == "token_count" then .sessionId += "-sequence" | .eventId += "-sequence"
    else
      .eventId += "-sequence" |
      if .kind == "t3_pr_link" then .threadId = "fixture:sequence" | .repository = "fixture/sequence"
      else
        .threadKey = "fixture:sequence" |
        if .kind == "t3_activity_run" then .run.sessionId += "-sequence" | .run.id += "-sequence"
        else .t3RunId += "-sequence" end
      end
    end;
  .streams |= map(.stream.fixture = "plant-sequence" |
    .values |= map(.[1] as $line | ($line | fromjson) as $record |
      select((($record.repository == "fixture/cycles" and ($record.prNumber == "10" or $record.prNumber == "11")) or
        (($record.threadKey // $record.sessionId // "") | test("^fixture(:cycle|-cycle-session)-(10|11)$")))
        and $record.observedMs <= $limit) |
      .[1] = ($record | for_sequence | tojson)))
' --argjson limit "$cycle_cutoff" "$job/pr-delivery-cycle-evidence.json" > "$job/plant-sequence.json"
loki_http loki/api/v1/push --json @"$job/plant-sequence.json"
sequence_request=$(jq -nc --argjson cutoff "$((cycle_cutoff + 3))" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$sequence_request" plant-sequence > "$job/plant-sequence-receipt.json"
sequence_spend=$(postgres "SELECT recent #>> '{spendBefore,count}',recent #>> '{spendBefore,sum}',
  recent #>> '{spendAfter,count}',recent #>> '{spendAfter,sum}'
  FROM plow_read.repository_plant WHERE repository='fixture/sequence'")
[[ $sequence_spend == '2|3960000000|2|3960000000' ]]
sequence_totals=$(postgres "SELECT pr_number,observed_total_usd_nano IS NULL,spend_status,sequential_spend_usd_nano,sequential_spend_coverage,sequential_priced_requests
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/sequence' ORDER BY pr_number")
[[ $sequence_totals == $'10|t|ambiguous|3960000000|sequential-estimate|2\n11|t|ambiguous|3960000000|sequential-estimate|2' ]]

jq '
  ([.streams[0].values[][1] | fromjson | select(.prNumber == "10") | .mergedMs][0]) as $previous |
  .streams |= map(.stream.fixture = "overlapping-cycle" |
    .values |= map(.[1] |= (fromjson |
      .eventId += "-overlap" |
      if .kind == "github_pr" then .repository = "fixture/overlap" |
        if .prNumber == "11" then .openedMs = $previous-1000 else . end
      elif .kind == "token_count" then .sessionId += "-overlap"
      elif .kind == "t3_pr_link" then .repository = "fixture/overlap" | .threadId += "-overlap"
      else .threadKey += "-overlap" |
        if .kind == "t3_activity_run" then .run.sessionId += "-overlap" | .run.id += "-overlap"
        else .t3RunId += "-overlap" end
      end | tojson)))
' "$job/plant-sequence.json" > "$job/pr-overlap.json"
loki_http loki/api/v1/push --json @"$job/pr-overlap.json"
overlap_request=$(jq -nc --argjson cutoff "$((cycle_cutoff + 4))" '{cutoffMs:$cutoff}')
invoke PlowCycleTime/cycleTime "$overlap_request" delivery-cycle-overlap > "$job/pr-overlap-receipt.json"
overlap_totals=$(postgres "SELECT pr_number,spend_status,sequential_spend_usd_nano IS NULL
  FROM plow_read.repository_pr_cycle_samples WHERE repository='fixture/overlap' ORDER BY pr_number")
[[ $overlap_totals == $'10|ambiguous|t\n11|ambiguous|t' ]]
