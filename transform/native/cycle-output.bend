import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../overview/pr-cycle-time.bend as T
import ../overview/delivery-cycle.bend as D
import ../overview/delivery-cycle/cohorts.bend as C
import ../overview/delivery-cycle/plant.bend as P
import ../overview/delivery-cycle/overview.bend as Overview
import ../overview/delivery-spend.bend as S
import ../runtime/json.bend as W
import ./output.bend as O

def fields(merged: Nat, samples: Nat, p50: Maybe<&2,Nat>, p90: Maybe<&2,Nat>, p95: Maybe<&2,Nat>,
    p99: Maybe<&2,Nat>) -> List<&1,String & V.Json>:
  [("mergedCount",O.number(merged)),("sampleCount",O.number(samples)),("p50Ms",O.optional(Nat,O.number,p50)),
    ("p90Ms",O.optional(Nat,O.number,p90)),("p95Ms",O.optional(Nat,O.number,p95)),("p99Ms",O.optional(Nat,O.number,p99))]

def hour(value: T.Hour) -> V.Json:
  match value:
    case T.Hour{at,merged,samples,p50,p90,p95,p99}:
      J.obj(("hourMs",O.number(at)) <> fields(merged,samples,p50,p90,p95,p99))

def day(value: T.Daily) -> V.Json:
  match value:
    case T.Daily{at,merged,samples,p50,p90,p95,p99,hours}:
      J.obj(("dayMs",O.number(at)) <> ("hours",O.array(~T.Hour,~hour,hours)) <> fields(merged,samples,p50,p90,p95,p99))

def estimate(found: Map<&2,P.SpendEstimate> & P.SpendEstimate) -> List<&1,String & V.Json>:
  match found:
    case (_,P.NoEstimate{}): []
    case (_,P.SpendEstimate{amount,coverage,priced}):
      [("sequentialSpendUsdNano",O.number(amount)),("sequentialSpendCoverage",J.str(coverage)),
        ("sequentialPricedRequests",O.number(priced))]

def sample(value: C.Cycle, estimates: Map<&2,P.SpendEstimate>) -> V.Json:
  match value:
    case C.Cycle{+repo,+pr,opened,merged,thread,started,elapsed,wait,adjusted,status,C.Phases{before,after},S.Cost{usd,priced,unpriced,spend_status,+before_spend,+after_spend},head}:
      J.obj(List.append(&1,String & V.Json,[("repository",J.str(repo)),("prNumber",J.str(pr)),("openedMs",O.optional(Nat,O.number,opened)),
        ("mergedMs",O.number(merged)),("mergeSha",J.str(head)),("threadKey",O.optional(String,J.str,thread)),
        ("startedMs",O.optional(Nat,O.number,started)),("elapsedMs",O.optional(Nat,O.number,elapsed)),
        ("humanWaitMs",O.optional(Nat,O.number,wait)),("adjustedElapsedMs",O.optional(Nat,O.number,adjusted)),("status",J.str(status)),
        ("estimatedUsdNano",O.optional(Nat,O.number,usd)),("pricedRequests",O.number(priced)),("unpricedRequests",O.number(unpriced)),
        ("spendStatus",J.str(spend_status)),
        ("beforeOpenAdjustedMs",O.optional(Nat,O.number,before)),("afterOpenAdjustedMs",O.optional(Nat,O.number,after)),
        ("observedBeforeOpenUsdNano",O.optional(Nat,O.number,before_spend)),("observedAfterOpenUsdNano",O.optional(Nat,O.number,after_spend)),
        ("observedTotalUsdNano",O.optional(Nat,O.number,P.phase_total(before_spend,after_spend)))],
        estimate(Map.get(P.SpendEstimate,P.NoEstimate{},estimates,W.key(repo,pr)))))

def samples(rows: List<&2,C.Cycle>, +estimates: Map<&2,P.SpendEstimate>) -> V.Json:
  match rows:
    case []: V.JNil{}
    case row <> tail: V.JCons{sample(row,estimates),samples(tail,estimates)}

def period(value: C.Period) -> V.Json:
  match value:
    case C.Period{name,start,end,merged,timed,average,unlinked,ambiguous,missing,priced,cost}:
      J.obj([("period",J.str(name)),("windowStartMs",O.number(start)),("windowEndMs",O.number(end)),
        ("mergedCount",O.number(merged)),("timedCount",O.number(timed)),("averageElapsedMs",O.optional(Nat,O.number,average)),
        ("unlinkedCount",O.number(unlinked)),("ambiguousCount",O.number(ambiguous)),("missingStartCount",O.number(missing)),
        ("pricedCount",O.number(priced)),("averageUsdNano",O.optional(Nat,O.number,cost))])

def comparison(value: C.Comparison) -> V.Json:
  match value:
    case C.Comparison{repo,baseline,recent,status,direction,spend_status,spend_direction}:
      J.obj([("repository",J.str(repo)),("baseline",period(baseline)),("recent",period(recent)),
        ("comparisonStatus",J.str(status)),("direction",J.str(direction)),
        ("spendComparisonStatus",J.str(spend_status)),("spendDirection",J.str(spend_direction))])

def measure(row: P.Measure) -> V.Json:
  match row:
    case P.Measure{count,sum}: J.obj([("count",O.number(count)),("sum",O.number(sum))])

def cohort_fields(row: P.Cohort) -> List<&1,String & V.Json>:
  match row:
    case P.Cohort{count,a,b,c,d,_,_}:
      [("prs",O.number(count)),("timeBefore",measure(a)),("timeAfter",measure(b)),
        ("spendBefore",measure(c)),("spendAfter",measure(d))]

def cohort(row: P.Cohort) -> V.Json:
  J.obj(cohort_fields(row))

def phase_point(row: P.PhasePoint) -> V.Json:
  match row:
    case P.PhasePoint{merged,values}:
      J.obj([("mergedMs",O.number(merged)),("cohort",cohort(values))])

def plant(row: P.Report) -> V.Json:
  match row:
    case P.Report{repo,preceding,recent,prior,P.Scores{a,b,c,d},score,quality,trend}:
      +current = J.obj(("phaseTrend",O.array(~P.PhasePoint,~phase_point,trend)) <> cohort_fields(recent))
      J.obj([("repository",J.str(repo)),("preceding",J.str(preceding)),("recent",current),("prior",cohort(prior)),
        ("timeBeforeBps",O.optional(Nat,O.number,a)),("timeAfterBps",O.optional(Nat,O.number,b)),
        ("spendBeforeBps",O.optional(Nat,O.number,c)),("spendAfterBps",O.optional(Nat,O.number,d)),
        ("plantBps",O.optional(Nat,O.number,score)),("qualityBps",O.number(quality))])

def overview(row: Overview.Sample) -> V.Json:
  match row:
    case Overview.Sample{repo,pr,rank,start,open_to_merge,gap}:
      J.obj([("repository",J.str(repo)),("prNumber",J.str(pr)),("rank",O.number(rank)),
        ("startMs",O.optional(Nat,O.number,start)),("openToMergeMs",O.optional(Nat,O.number,open_to_merge)),
        ("mergeGapMs",O.optional(Nat,O.number,gap))])

def delivery(value: D.Report) -> V.Json:
  match value:
    case D.Report{revision,start,partial,+rows,comparisons,sessions,missing,missing_runs,usage_start,usage_partial,scores,estimates}:
      J.obj([("revision",J.str(revision)),("threadWindowStartMs",O.number(start)),("threadPartial",J.bool(partial)),
        ("samples",V.JArr{samples(rows,estimates)}),("comparisons",O.array(~C.Comparison,~comparison,comparisons)),
        ("usageSessions",O.array(~String,~J.str,sessions)),("missingStartThreads",O.array(~String,~J.str,missing)),
        ("missingRunThreads",O.array(~String,~J.str,missing_runs)),("usageWindowStartMs",O.optional(Nat,O.number,usage_start)),
        ("usagePartial",J.bool(usage_partial)),("plant",O.array(~P.Report,~plant,scores)),
        ("overviewSamples",O.array(~Overview.Sample,~overview,Overview.report(rows)))])

def report(value: T.Report) -> V.Json:
  match value:
    case T.Rejected{}: V.JNull{}
    case T.Report{cutoffMs,partial,days,cycle}:
      J.obj([("cutoffMs",O.number(cutoffMs)),("partial",J.bool(partial)),("days",O.array(~T.Daily,~day,days)),
        ("deliveryCycle",O.optional(D.Report,delivery,cycle))])
