import Base
import ../runtime/json.bend as W

type Merge is Data:
  Missing{}
  Conflict{}
  Merge{openedMs: Nat, mergedMs: Nat}

type Day is Data:
  Day{dayMs: Nat, mergedCount: Nat, p50Ms: Maybe<&2,Nat>, p90Ms: Maybe<&2,Nat>, p95Ms: Maybe<&2,Nat>}

type Hour is Data:
  Hour{hourMs: Nat, mergedCount: Nat, p50Ms: Maybe<&2,Nat>, p90Ms: Maybe<&2,Nat>, p95Ms: Maybe<&2,Nat>}

type Daily is Data:
  Daily{dayMs: Nat, mergedCount: Nat, p50Ms: Maybe<&2,Nat>, p90Ms: Maybe<&2,Nat>, p95Ms: Maybe<&2,Nat>, hours: List<&2,Hour>}

type Sample is Data:
  Sample{mergedMs: Nat, durationMs: Nat}

type Report is Data:
  Rejected{}
  Report{cutoffMs: Nat, partial: Bool, days: List<&2,Daily>}

def retain(previous: Merge, +opened: Nat, +merged: Nat) -> Merge:
  match previous:
    case Missing{}: Merge{opened,merged}
    case Conflict{}: Conflict{}
    case Merge{old_open,old_merge}:
      Bool.pick(Merge,Bool.and(Nat.is_eq(opened,old_open),Nat.is_eq(merged,old_merge)),Merge{opened,merged},Conflict{})

type Index is Data:
  Index{merges: Map<&2,Merge>, partial: Bool}

type Buckets is Data:
  Buckets{days: Map<&2,List<&2,Sample>>, partial: Bool}

def replace_merge(found: Map<&2,Merge> & Merge, key: String, opened: Nat, merged: Nat, partial: Bool) -> Index:
  match found:
    case (table,old): Index{Map.set(&2,Merge,table,key,retain(old,opened,merged)),partial}

def insert(valid: Bool, inside: Bool, +key: String, +opened: Nat, +merged: Nat, indexed: Index) -> Index:
  match valid inside indexed:
    case False{} _ Index{merges,_}: Index{merges,True{}}
    case True{} False{} indexed: indexed
    case True{} True{} Index{merges,partial}:
      replace_merge(Map.get(Merge,Missing{},merges,key),key,opened,merged,partial)

def index_merge(opened: Maybe<&2,Nat>, merged: Maybe<&2,Nat>, +repo: String, +pr: String,
    from: Nat, to: Nat, indexed: Index) -> Index:
  match opened merged indexed:
    case Some{+a} Some{+b} indexed:
      insert(Bool.and(W.named(repo),Bool.and(W.named(pr),Bool.and(Nat.is_gt(a,0n),Nat.is_le(a,b)))),
        Bool.and(Nat.is_ge(b,from),Nat.is_lt(b,to)),W.key(repo,pr),a,b,indexed)
    case _ _ Index{merges,_}: Index{merges,True{}}

def ingest(source: String, kind: String, status: String, +row: W.Value, from: Nat, to: Nat, indexed: Index) -> Index:
  match source kind status:
    case "github_history" "github_pr" "merged":
      index_merge(W.clock(row,"openedMs"),W.clock(row,"mergedMs"),W.field(row,"repository"),W.field(row,"prNumber"),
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

def add_sample(found: Map<&2,List<&2,Sample>> & List<&2,Sample>, key: String, sample: Sample, partial: Bool) -> Buckets:
  match found:
    case (table,values): Buckets{Map.set(&2,List<&2,Sample>,table,key,sample <> values),partial}

def group(merges: List<&2,Merge>, buckets: Buckets) -> Buckets:
  match merges buckets:
    case [] buckets: buckets
    case Merge{openedMs,+mergedMs} <> tail Buckets{days,partial}:
      +key = Nat.show(day_start(mergedMs))
      group(tail,add_sample(Map.get(List<&2,Sample>,[],days,key),key,Sample{mergedMs,Nat.sub(mergedMs,openedMs)},partial))
    case Conflict{} <> tail Buckets{days,_}: group(tail,Buckets{days,True{}})
    case _ <> tail buckets: group(tail,buckets)

def hour_start(at: Nat) -> Nat:
  Nat.mul(Nat.div(at,3600000n),3600000n)

def add_hour(found: Map<&2,List<&2,Nat>> & List<&2,Nat>, key: String, duration: Nat) -> Map<&2,List<&2,Nat>>:
  match found:
    case (table,values): Map.set(&2,List<&2,Nat>,table,key,duration <> values)

def group_hours(samples: List<&2,Sample>, hours: Map<&2,List<&2,Nat>>) -> Map<&2,List<&2,Nat>>:
  match samples:
    case []: hours
    case Sample{merged,duration} <> tail:
      +key = Nat.show(hour_start(merged))
      group_hours(tail,add_hour(Map.get(List<&2,Nat>,[],hours,key),key,duration))

def durations(samples: List<&2,Sample>) -> List<&2,Nat>:
  match samples:
    case []: []
    case Sample{_,duration} <> tail: duration <> durations(tail)

def at(values: List<&2,Nat>, rank: Nat) -> Maybe<&2,Nat>:
  match values rank:
    case [] _: None{}
    case value <> _ 1n: Some{value}
    case _ <> tail 1n+n: at(tail,n)
    case _ _: None{}

def percentile(values: List<&2,Nat>, count: Nat, p: Nat) -> Maybe<&2,Nat>:
  at(values,Nat.div(Nat.add(Nat.mul(count,p),99n),100n))

def summarize(+values: List<&2,Nat>, day: Nat) -> Day:
  +count = List.length(&2,Nat,values)
  +sorted = List.sort(~Nat,~Nat.is_lt,values)
  Day{day,count,percentile(sorted,count,50n),percentile(sorted,count,90n),percentile(sorted,count,95n)}

def hourly(summary: Day) -> Hour:
  match summary:
    case Day{at,count,p50,p90,p95}: Hour{at,count,p50,p90,p95}

def daily(summary: Day, hours: List<&2,Hour>) -> Daily:
  match summary:
    case Day{at,count,p50,p90,p95}: Daily{at,count,p50,p90,p95,hours}

def hours(count: Nat, found: Map<&2,List<&2,Nat>> & List<&2,Nat>, +at: Nat) -> List<&2,Hour>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{table,values}:
      +next = Nat.add(at,3600000n)
      hourly(summarize(values,at)) <> hours(n,Map.get(List<&2,Nat>,[],table,Nat.show(next)),next)

def summarize_day(+samples: List<&2,Sample>, +day: Nat, cutoff: Nat) -> Daily:
  end = Nat.min(Nat.add(day,86400000n),cutoff)
  count = Nat.div(Nat.add(Nat.sub(end,day),3599999n),3600000n)
  grouped = group_hours(samples,Map.new(&2,List<&2,Nat>))
  daily(summarize(durations(samples),day),hours(count,Map.get(List<&2,Nat>,[],grouped,Nat.show(day)),day))

def series(count: Nat, found: Map<&2,List<&2,Sample>> & List<&2,Sample>, +day: Nat, +cutoff: Nat) -> List<&2,Daily>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{table,values}:
      +next = Nat.add(day,86400000n)
      summarize_day(values,day,cutoff) <> series(n,Map.get(List<&2,Sample>,[],table,Nat.show(next)),next,cutoff)

def summarize_days(buckets: Buckets, +start: Nat, +cutoff: Nat) -> Report:
  match buckets:
    case Buckets{days,partial}: Report{cutoff,partial,series(28n,Map.get(List<&2,Sample>,[],days,Nat.show(start)),start,cutoff)}

def summarize_index(indexed: Index, start: Nat, cutoff: Nat) -> Report:
  match indexed:
    case Index{merges,partial}:
      summarize_days(group(Map.values(&2,Merge,merges),Buckets{Map.new(&2,List<&2,Sample>),partial}),start,cutoff)

def checked(valid: Bool, +start: Nat, +cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  match valid:
    case False{}: Rejected{}
    case True{}:
      summarize_index(index(rows,start,cutoff,Index{Map.new(&2,Merge),partial}),start,cutoff)

def cycle_time(from: Nat, +cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  +today = day_start(cutoff)
  +start = Nat.sub(today,2332800000n)
  checked(Bool.and(Nat.is_ge(today,2332800000n),Nat.is_eq(start,from)),start,cutoff,partial,rows)

def parsed(from: Maybe<&2,Nat>, cutoff: Maybe<&2,Nat>, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  match from cutoff:
    case Some{start} Some{end}: cycle_time(start,end,partial,rows)
    case _ _: Rejected{}

def cycle_time_v1(from: String, cutoff: String, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  parsed(Nat.read(from),Nat.read(cutoff),partial,rows)
