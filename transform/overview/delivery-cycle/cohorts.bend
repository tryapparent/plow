import Base
import ../../runtime/json.bend as W
import ../delivery-spend.bend as Spend
import ../delivery-waits.bend as Wait

type Phases is Data:
  Phases{beforeOpenMs: Maybe<&2,Nat>, afterOpenMs: Maybe<&2,Nat>}

type Cycle is Data:
  Cycle{repository: String, prNumber: String, openedMs: Maybe<&2,Nat>, mergedMs: Nat,
    threadKey: Maybe<&2,String>, startedMs: Maybe<&2,Nat>, elapsedMs: Maybe<&2,Nat>,
    humanWaitMs: Maybe<&2,Nat>, adjustedElapsedMs: Maybe<&2,Nat>, status: String, phases: Phases, spend: Spend.Cost, mergeSha: String}

def phases(opened: Maybe<&2,Nat>, +thread: String, +start: Nat, merged: Nat, total_wait: Nat,
    waits: Map<&2,List<&2,Wait.Interval>>) -> Phases:
  match opened:
    case None{}: Phases{None{},None{}}
    case Some{+at}:
      +before_wait = Wait.elapsed(waits,thread,start,at)
      Phases{Some{Nat.sub(Nat.sub(at,start),before_wait)},
        Some{Nat.sub(Nat.sub(merged,at),Nat.sub(total_wait,before_wait))}}

type Totals is Data:
  Totals{merged: Nat, timed: Nat, elapsed: Nat, unlinked: Nat, ambiguous: Nat, missing: Nat, priced: Nat, spend: Nat}

type Period is Data:
  Period{period: String, windowStartMs: Nat, windowEndMs: Nat, mergedCount: Nat, timedCount: Nat,
    averageElapsedMs: Maybe<&2,Nat>, unlinkedCount: Nat, ambiguousCount: Nat, missingStartCount: Nat,
    pricedCount: Nat, averageUsdNano: Maybe<&2,Nat>}

type Comparison is Data:
  Comparison{repository: String, baseline: Period, recent: Period, comparisonStatus: String, direction: String,
    spendComparisonStatus: String, spendDirection: String}

def empty() -> Totals:
  Totals{0n,0n,0n,0n,0n,0n,0n,0n}

def count_spend(totals: Totals, spend: Maybe<&2,Nat>) -> Totals:
  match totals spend:
    case Totals{merged,timed,elapsed,u,a,m,priced,cost} Some{amount}:
      Totals{merged,timed,elapsed,u,a,m,Nat.add(priced,1n),Nat.add(cost,amount)}
    case totals _: totals

def add(totals: Totals, duration: Maybe<&2,Nat>, status: String, spend: Maybe<&2,Nat>) -> Totals:
  match totals duration status:
    case Totals{merged,timed,elapsed,u,a,m,priced,cost} Some{at} _:
      count_spend(Totals{Nat.add(merged,1n),Nat.add(timed,1n),Nat.add(elapsed,at),u,a,m,priced,cost},spend)
    case Totals{merged,timed,elapsed,u,a,m,priced,cost} _ "unlinked":
      Totals{Nat.add(merged,1n),timed,elapsed,Nat.add(u,1n),a,m,priced,cost}
    case Totals{merged,timed,elapsed,u,a,m,priced,cost} _ "ambiguous":
      Totals{Nat.add(merged,1n),timed,elapsed,u,Nat.add(a,1n),m,priced,cost}
    case Totals{merged,timed,elapsed,u,a,m,priced,cost} _ "partial-human-wait":
      count_spend(Totals{Nat.add(merged,1n),timed,elapsed,u,a,m,priced,cost},spend)
    case Totals{merged,timed,elapsed,u,a,m,priced,cost} _ _:
      Totals{Nat.add(merged,1n),timed,elapsed,u,a,Nat.add(m,1n),priced,cost}

type Repository is Data:
  Repository{repository: String, baseline: Totals, recent: Totals}

def add_period(found: Map<&2,Repository> & Repository, +repo: String, baseline: Bool, recent: Bool,
    +elapsed: Maybe<&2,Nat>, +status: String, +spend: Maybe<&2,Nat>) -> Map<&2,Repository>:
  match found:
    case (table,Repository{_,+old,+new}):
      Map.set(&2,Repository,table,repo,Repository{repo,
        Bool.pick(Totals,baseline,add(old,elapsed,status,spend),old),
        Bool.pick(Totals,recent,add(new,elapsed,status,spend),new)})

def inside(+at: Nat, from: Nat, to: Nat) -> Bool:
  Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,to))

def group(rows: List<&2,Cycle>, +start: Nat, +split: Nat, +end: Nat,
    groups: Map<&2,Repository>) -> Map<&2,Repository>:
  match rows:
    case []: groups
    case Cycle{+repo,_,_,+merged,_,_,_,_,elapsed,status,_,Spend.Cost{spend,_,_,_,_,_},_} <> rest:
      group(rest,start,split,end,add_period(Map.get(Repository,Repository{repo,empty(),empty()},groups,repo),repo,
        inside(merged,start,split),inside(merged,split,end),elapsed,status,spend))

def average(+count: Nat, elapsed: Nat) -> Maybe<&2,Nat>:
  match count:
    case 0n: None{}
    case _: Some{Nat.div(elapsed,count)}

def period(totals: Totals, name: String, start: Nat, end: Nat) -> Period:
  match totals:
    case Totals{merged,+timed,elapsed,u,a,m,+priced,spend}:
      Period{name,start,end,merged,timed,average(timed,elapsed),u,a,m,priced,average(priced,spend)}

def direction(old: Maybe<&2,Nat>, current: Maybe<&2,Nat>) -> String:
  match old current:
    case Some{+a} Some{+b}:
      Bool.pick(String,Nat.is_eq(a,b),"unchanged",Bool.pick(String,Nat.is_lt(b,a),"improved","worsened"))
    case _ _: "unavailable"

def compare(+previous_merged: Nat, +recent_merged: Nat, +previous_count: Nat, +recent_count: Nat,
    old: Maybe<&2,Nat>, new: Maybe<&2,Nat>, partial: Bool) -> String & String:
  +complete = Bool.and(Bool.not(partial),Bool.and(Nat.is_eq(previous_merged,previous_count),Nat.is_eq(recent_merged,recent_count)))
  +enough = Bool.and(Nat.is_ge(previous_count,5n),Nat.is_ge(recent_count,5n))
  (Bool.pick(String,complete,Bool.pick(String,enough,"comparable","insufficient-samples"),"partial-evidence"),
    Bool.pick(String,Bool.and(complete,enough),direction(old,new),"unavailable"))

def compared(repo: String, old: Period, recent: Period, time: String & String, spend: String & String) -> Comparison:
  match time spend:
    case Tuple{status,time_direction} Tuple{spend_status,spend_direction}:
      Comparison{repo,old,recent,status,time_direction,spend_status,spend_direction}

def comparison(repo: String, +old: Period, +recent: Period, +partial: Bool, usage_partial: Bool) -> Comparison:
  match old recent:
    case Period{_,_,_,+previous_merged,previous_timed,a,_,_,_,previous_priced,c}
         Period{_,_,_,+recent_merged,recent_timed,b,_,_,_,recent_priced,d}:
      compared(repo,old,recent,compare(previous_merged,recent_merged,previous_timed,recent_timed,a,b,partial),
        compare(previous_merged,recent_merged,previous_priced,recent_priced,c,d,Bool.or(partial,usage_partial)))

def periods(rows: List<&2,Repository>, +start: Nat, +split: Nat, +end: Nat, +partial: Bool,
    +usage_partial: Bool) -> List<&2,Comparison>:
  match rows:
    case []: []
    case Repository{repo,baseline,recent} <> rest:
      comparison(repo,period(baseline,"baseline",start,split),period(recent,"recent",split,end),partial,usage_partial) <>
        periods(rest,start,split,end,partial,usage_partial)

def compare_rows(rows: List<&2,Cycle>, +start: Nat, +split: Nat, +end: Nat, partial: Bool,
    usage_partial: Bool) -> List<&2,Comparison>:
  periods(Map.values(&2,Repository,group(rows,start,split,end,Map.new(&2,Repository))),start,split,end,partial,usage_partial)

def newer_receipt(+x: Nat, +y: Nat, a: Maybe<&2,Nat>, b: Maybe<&2,Nat>) -> Bool:
  match a b:
    case Some{p} Some{q}: Bool.or(Nat.is_gt(x,y),Bool.and(Nat.is_eq(x,y),Nat.is_gt(p,q)))
    case _ _: Nat.is_gt(x,y)

def newer(a: Cycle, b: Cycle) -> Bool:
  match a b:
    case Cycle{_,p,_,x,_,_,_,_,_,_,_,_,_} Cycle{_,q,_,y,_,_,_,_,_,_,_,_,_}: newer_receipt(x,y,Nat.read(p),Nat.read(q))

def missing_starts(rows: List<&2,Cycle>, +earliest: Nat) -> List<&2,String>:
  match rows:
    case []: []
    case Cycle{_,_,_,merged,Some{thread},_,_,_,_,"missing-start",_,_,_} <> rest:
      Bool.pick(List<&2,String>,Nat.is_ge(merged,earliest),thread <> missing_starts(rest,earliest),[])
    case _ <> rest: missing_starts(rest,earliest)

def recovery_threads(rows: List<&2,Cycle>, earliest: Nat) -> List<&2,String>:
  missing_starts(List.sort(~Cycle,~newer,rows),earliest)
