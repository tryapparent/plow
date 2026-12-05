import Base
import ../runtime/json.bend as W
import ../runtime/pair.bend as P
import ./delivery-cycle.bend as Delivery
import ./delivery-spend.bend as Spend

type Merge is Data:
  Missing{}
  Conflict{}
  Merge{repository: String, prNumber: String, opened: OpenClock, mergedMs: Nat, head: P.TextClaim}

type OpenClock is Data:
  Unobserved{}
  Disputed{}
  Opened{ms: Nat}

type Bucket is Data:
  Bucket{mergedCount: Nat, sampleCount: Nat, p50Ms: Maybe<&2,Nat>, p90Ms: Maybe<&2,Nat>,
    p95Ms: Maybe<&2,Nat>, p99Ms: Maybe<&2,Nat>}

type Hour is Data:
  Hour{hourMs: Nat, mergedCount: Nat, sampleCount: Nat, p50Ms: Maybe<&2,Nat>, p90Ms: Maybe<&2,Nat>,
    p95Ms: Maybe<&2,Nat>, p99Ms: Maybe<&2,Nat>}

type Daily is Data:
  Daily{dayMs: Nat, mergedCount: Nat, sampleCount: Nat, p50Ms: Maybe<&2,Nat>, p90Ms: Maybe<&2,Nat>,
    p95Ms: Maybe<&2,Nat>, p99Ms: Maybe<&2,Nat>, hours: List<&2,Hour>}

type Sample is Data:
  Sample{mergedMs: Nat, durationMs: Maybe<&2,Nat>}

type Report is Data:
  Rejected{}
  Report{cutoffMs: Nat, partial: Bool, days: List<&2,Daily>, deliveryCycle: Maybe<&2,Delivery.Report>}

def open_clock(opened: Maybe<&2,Nat>, merged: Nat) -> OpenClock:
  match opened:
    case None{}: Unobserved{}
    case Some{+at}:
      Bool.pick(OpenClock,Bool.and(Nat.is_gt(at,0n),Nat.is_le(at,merged)),Opened{at},Unobserved{})

def reconcile(previous: OpenClock, next: OpenClock) -> OpenClock:
  match previous next:
    case Disputed{} _: Disputed{}
    case _ Disputed{}: Disputed{}
    case Unobserved{} next: next
    case previous Unobserved{}: previous
    case Opened{+old} Opened{at}:
      Bool.pick(OpenClock,Nat.is_eq(old,at),Opened{old},Disputed{})

def retain(previous: Merge, +repo: String, +pr: String, opened: OpenClock, +merged: Nat, +head: String) -> Merge:
  match previous:
    case Missing{}: Merge{repo,pr,opened,merged,P.text_claim(P.Absent{},head)}
    case Conflict{}: Conflict{}
    case Merge{_,_,old_open,old_merge,old_head}:
      Bool.pick(Merge,Nat.is_eq(merged,old_merge),Merge{repo,pr,reconcile(old_open,opened),merged,P.text_claim(old_head,head)},Conflict{})

type Index is Data:
  Index{merges: Map<&2,Merge>, partial: Bool}

type Buckets is Data:
  Buckets{days: Map<&2,List<&2,Sample>>, partial: Bool}

def replace_merge(found: Map<&2,Merge> & Merge, key: String, repo: String, pr: String,
    opened: OpenClock, merged: Nat, head: String, partial: Bool) -> Index:
  match found:
    case (table,old): Index{Map.set(&2,Merge,table,key,retain(old,repo,pr,opened,merged,head)),partial}

def insert(valid: Bool, inside: Bool, +repo: String, +pr: String, opened: OpenClock, merged: Nat, head: String, indexed: Index) -> Index:
  match valid inside indexed:
    case False{} _ Index{merges,_}: Index{merges,True{}}
    case True{} False{} indexed: indexed
    case True{} True{} Index{merges,partial}:
      +key = W.key(repo,pr)
      replace_merge(Map.get(Merge,Missing{},merges,key),key,repo,pr,opened,merged,head,partial)

def index_merge(opened: Maybe<&2,Nat>, merged: Maybe<&2,Nat>, +repo: String, +pr: String, head: String,
    from: Nat, to: Nat, indexed: Index) -> Index:
  match merged indexed:
    case Some{+b} indexed:
      insert(Bool.and(W.named(repo),Bool.and(W.named(pr),Nat.is_gt(b,0n))),
        Bool.and(Nat.is_ge(b,from),Nat.is_lt(b,to)),String.to_lower(repo),pr,open_clock(opened,b),b,head,indexed)
    case _ Index{merges,_}: Index{merges,True{}}

def ingest(source: String, kind: String, status: String, +row: W.Value, from: Nat, to: Nat, indexed: Index) -> Index:
  match source kind status:
    case "github_history" "github_pr" "merged":
      index_merge(W.clock(row,"openedMs"),W.clock(row,"mergedMs"),W.field(row,"repository"),W.field(row,"prNumber"),W.field(row,"mergeSha"),
        from,to,indexed)
    case _ _ _: indexed

def index(rows: List<&2,W.InputRow>, +from: Nat, +to: Nat, indexed: Index) -> Index:
  match rows:
    case []: indexed
    case W.InputRow{_,+envelope} <> tail:
      +row = W.at(envelope,"record")
      +source = W.field(W.at(W.at(envelope,"reference"),"labels"),"plow_source")
      index(tail,from,to,ingest(source,W.field(row,"kind"),W.field(row,"status"),row,from,to,indexed))

def day_start(at: Nat) -> Nat:
  Nat.mul(Nat.div(at,86400000n),86400000n)

def add_sample(found: Map<&2,List<&2,Sample>> & List<&2,Sample>, key: String, sample: Sample) -> Map<&2,List<&2,Sample>>:
  match found:
    case (table,values): Map.set(&2,List<&2,Sample>,table,key,sample <> values)

def collect(opened: OpenClock, +merged: Nat, days: Map<&2,List<&2,Sample>>, partial: Bool) -> Buckets:
  match opened:
    case Opened{at}:
      +key = Nat.show(day_start(merged))
      Buckets{add_sample(Map.get(List<&2,Sample>,[],days,key),key,Sample{merged,Some{Nat.sub(merged,at)}}),partial}
    case _:
      +key = Nat.show(day_start(merged))
      Buckets{add_sample(Map.get(List<&2,Sample>,[],days,key),key,Sample{merged,None{}}),True{}}

def group(merges: List<&2,Merge>, buckets: Buckets) -> Buckets:
  match merges buckets:
    case [] buckets: buckets
    case Merge{_,_,opened,mergedMs,_} <> tail Buckets{days,partial}:
      group(tail,collect(opened,mergedMs,days,partial))
    case Conflict{} <> tail Buckets{days,_}: group(tail,Buckets{days,True{}})
    case _ <> tail buckets: group(tail,buckets)

def hour_start(at: Nat) -> Nat:
  Nat.mul(Nat.div(at,3600000n),3600000n)

def group_hours(samples: List<&2,Sample>, hours: Map<&2,List<&2,Sample>>) -> Map<&2,List<&2,Sample>>:
  match samples:
    case []: hours
    case Sample{+merged,duration} <> tail:
      +key = Nat.show(hour_start(merged))
      group_hours(tail,add_sample(Map.get(List<&2,Sample>,[],hours,key),key,Sample{merged,duration}))

def durations(samples: List<&2,Sample>) -> List<&2,Nat>:
  match samples:
    case []: []
    case Sample{_,Some{duration}} <> tail: duration <> durations(tail)
    case _ <> tail: durations(tail)

def at(values: List<&2,Nat>, rank: Nat) -> Maybe<&2,Nat>:
  match values rank:
    case [] _: None{}
    case value <> _ 1n: Some{value}
    case _ <> tail 1n+n: at(tail,n)
    case _ _: None{}

def percentile(values: List<&2,Nat>, count: Nat, p: Nat) -> Maybe<&2,Nat>:
  at(values,Nat.div(Nat.add(Nat.mul(count,p),99n),100n))

def summarize(+samples: List<&2,Sample>) -> Bucket:
  +values = durations(samples)
  +count = List.length(&2,Nat,values)
  +sorted = List.sort(~Nat,~Nat.is_lt,values)
  Bucket{List.length(&2,Sample,samples),count,percentile(sorted,count,50n),percentile(sorted,count,90n),
    percentile(sorted,count,95n),percentile(sorted,count,99n)}

def hourly(summary: Bucket, at: Nat) -> Hour:
  match summary:
    case Bucket{merged,samples,p50,p90,p95,p99}: Hour{at,merged,samples,p50,p90,p95,p99}

def daily(summary: Bucket, at: Nat, hours: List<&2,Hour>) -> Daily:
  match summary:
    case Bucket{merged,samples,p50,p90,p95,p99}: Daily{at,merged,samples,p50,p90,p95,p99,hours}

def hours(count: Nat, found: Map<&2,List<&2,Sample>> & List<&2,Sample>, +at: Nat) -> List<&2,Hour>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{table,values}:
      +next = Nat.add(at,3600000n)
      hourly(summarize(values),at) <> hours(n,Map.get(List<&2,Sample>,[],table,Nat.show(next)),next)

def summarize_day(+samples: List<&2,Sample>, +day: Nat, cutoff: Nat) -> Daily:
  end = Nat.min(Nat.add(day,86400000n),cutoff)
  count = Nat.div(Nat.add(Nat.sub(end,day),3599999n),3600000n)
  grouped = group_hours(samples,Map.new(&2,List<&2,Sample>))
  daily(summarize(samples),day,hours(count,Map.get(List<&2,Sample>,[],grouped,Nat.show(day)),day))

def series(count: Nat, found: Map<&2,List<&2,Sample>> & List<&2,Sample>, +day: Nat, +cutoff: Nat) -> List<&2,Daily>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{table,values}:
      +next = Nat.add(day,86400000n)
      summarize_day(values,day,cutoff) <> series(n,Map.get(List<&2,Sample>,[],table,Nat.show(next)),next,cutoff)

def summarize_days(buckets: Buckets, +start: Nat, +cutoff: Nat, delivery: Maybe<&2,Delivery.Report>) -> Report:
  match buckets:
    case Buckets{days,partial}: Report{cutoff,partial,series(28n,Map.get(List<&2,Sample>,[],days,Nat.show(start)),start,cutoff),delivery}

type Cohort is Data:
  Cohort{pulls: List<&2,Delivery.PullRequest>, partial: Bool}

def opened_at(clock: OpenClock) -> Maybe<&2,Nat>:
  match clock:
    case Opened{at}: Some{at}
    case _: None{}

def cohort(rows: List<&2,Merge>, state: Cohort) -> Cohort:
  match rows state:
    case [] state: state
    case Merge{repository,pr,opened,merged,head} <> rest Cohort{pulls,partial}:
      cohort(rest,Cohort{Delivery.PullRequest{repository,pr,opened_at(opened),merged,P.text_value(head)} <> pulls,partial})
    case Conflict{} <> rest Cohort{pulls,_}: cohort(rest,Cohort{pulls,True{}})
    case _ <> rest state: cohort(rest,state)

def delivery(cohort: Cohort, +cutoff: Nat, floor: Nat, t3_partial: Bool, rows: List<&2,W.InputRow>,
    usage: Spend.Input) -> Delivery.Report:
  match cohort:
    case Cohort{pulls,partial}: Delivery.report(cutoff,day_start(cutoff),floor,t3_partial,partial,pulls,rows,usage)

def project(+merges: List<&2,Merge>, start: Nat, +cutoff: Nat, +partial: Bool,
    floor: Maybe<&2,Nat>, t3_partial: Bool, rows: List<&2,W.InputRow>, usage: Spend.Input) -> Report:
  match floor:
    case None{}: summarize_days(group(merges,Buckets{Map.new(&2,List<&2,Sample>),partial}),start,cutoff,None{})
    case Some{at}:
      +buckets = group(merges,Buckets{Map.new(&2,List<&2,Sample>),partial})
      summarize_days(buckets,start,cutoff,Some{delivery(cohort(merges,Cohort{[],partial}),cutoff,at,t3_partial,rows,usage)})

def summarize_index(indexed: Index, start: Nat, cutoff: Nat, floor: Maybe<&2,Nat>, t3_partial: Bool,
    rows: List<&2,W.InputRow>, usage: Spend.Input) -> Report:
  match indexed:
    case Index{merges,partial}:
      project(Map.values(&2,Merge,merges),start,cutoff,partial,floor,t3_partial,rows,usage)

def checked(valid: Bool, +start: Nat, +cutoff: Nat, partial: Bool, floor: Maybe<&2,Nat>,
    t3_partial: Bool, +rows: List<&2,W.InputRow>, usage: Spend.Input) -> Report:
  match valid:
    case False{}: Rejected{}
    case True{}:
      summarize_index(index(rows,start,cutoff,Index{Map.new(&2,Merge),partial}),start,cutoff,floor,t3_partial,rows,usage)

def cycle_time_with_spend(from: Nat, +cutoff: Nat, partial: Bool, floor: Maybe<&2,Nat>,
    t3_partial: Bool, rows: List<&2,W.InputRow>, usage: Spend.Input) -> Report:
  +today = day_start(cutoff)
  +start = Nat.sub(today,2332800000n)
  checked(Bool.and(Nat.is_ge(today,2332800000n),Nat.is_eq(start,from)),start,cutoff,partial,floor,t3_partial,rows,usage)

def cycle_time(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  cycle_time_with_spend(from,cutoff,partial,None{},False{},rows,Spend.NoUsage{})

def parsed(from: Maybe<&2,Nat>, cutoff: Maybe<&2,Nat>, partial: Bool, floor: Maybe<&2,Nat>,
    t3_partial: Bool, rows: List<&2,W.InputRow>, usage: Spend.Input) -> Report:
  match from cutoff:
    case Some{start} Some{end}: cycle_time_with_spend(start,end,partial,floor,t3_partial,rows,usage)
    case _ _: Rejected{}

def cycle_time_v1(from: String, cutoff: String, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  parsed(Nat.read(from),Nat.read(cutoff),partial,None{},False{},rows,Spend.NoUsage{})

def cycle_time_t3_v1(from: String, cutoff: String, partial: Bool, rows: List<&2,W.InputRow>, floor: String,
    t3_partial: Bool) -> Report:
  parsed(Nat.read(from),Nat.read(cutoff),partial,Nat.read(floor),t3_partial,rows,Spend.NoUsage{})

def cycle_time_t3_spend_v1(from: String, cutoff: String, partial: Bool, rows: List<&2,W.InputRow>, floor: String,
    t3_partial: Bool, usage_floor: String, usage_partial: Bool, usage: List<&2,W.InputRow>) -> Report:
  parsed(Nat.read(from),Nat.read(cutoff),partial,Nat.read(floor),t3_partial,rows,
    Spend.input(Nat.read(usage_floor),usage_partial,usage))
