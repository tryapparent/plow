import Base
import ../../runtime/json.bend as W
import ../../ci-verifier/trend.bend as Trend
import ../score.bend as S

type Action is Data:
  Action{session: String, run: String, id: String, evidence: String, start: Nat, end: Nat,
    value: Nat, order_scope: String, order_id: String, source: W.Value}

type Snapshot is Data:
  Snapshot{start: Nat, cutoff: Nat, partial: Bool, rows: List<&2,Action>}

type Forecast is Data:
  Forecast{id: String, registered: Nat, baseline_cutoff: Nat, from: Nat, until: Nat, limit: Nat, min: Nat}

type Cohort is Data:
  Cohort{coverage: String, cutoff: Nat, count: Nat, median_twice: Maybe<&2,Nat>, samples: List<&2,Action>}

def valid(item: Forecast) -> Bool:
  match item:
    case Forecast{id,+registered,+cutoff,+from,until,_,+minimum}:
      S.all([W.named(id),Nat.is_gt(cutoff,0n),Nat.is_le(cutoff,registered),
        Nat.is_lt(registered,from),Nat.is_lt(from,until),Nat.is_ge(minimum,2n),Nat.is_le(minimum,80n)])

def by_start(a: Action, b: Action) -> Bool:
  match a b:
    case Action{_,_,_,_,+x,_,_,+scope,id,_} Action{_,_,_,_,+y,_,_,+other,other_id,_}:
      Bool.pick(Bool,Nat.is_eq(x,y),
        Bool.pick(Bool,String.eq(scope,other),String.is_lt(id,other_id),String.is_lt(scope,other)),Nat.is_lt(x,y))

def eligible(item: Action, prefix: String, +from: Nat, +until: Nat, requires_run: Bool) -> Bool:
  match item:
    case Action{session,run,id,evidence,+start,+end,_,_,_,_}:
      S.all([W.named(session),Bool.or(Bool.not(requires_run),W.named(run)),String.starts_with(id,prefix),W.named(evidence),
        Nat.is_le(from,start),Nat.is_lt(start,until),Nat.is_le(start,end),Nat.is_le(end,until)])

def session(item: Action) -> String:
  match item:
    case Action{key,_,_,_,_,_,_,_,_,_}: key

def cohort_rows(rows: List<&2,Action>, +prefix: String, +from: Nat, +until: Nat, +requires_run: Bool, +seen: Map<&2,Bool>) -> List<&2,Action>:
  match rows:
    case []: []
    case +row <> rest:
      +key = session(row)
      +keep = Bool.and(eligible(row,prefix,from,until,requires_run),Bool.not(S.was_seen(Map.has(&2,Bool,seen,key))))
      +next = Bool.pick(Map<&2,Bool>,keep,Map.set(&2,Bool,seen,key,True{}),seen)
      +tail = cohort_rows(rest,prefix,from,until,requires_run,next)
      Bool.pick(List<&2,Action>,keep,row <> tail,tail)

def doubled_values(rows: List<&2,Action>) -> List<&2,Nat>:
  match rows:
    case []: []
    case Action{_,_,_,_,_,_,value,_,_,_} <> rest: Nat.mul(2n,value) <> doubled_values(rest)

def cohort_scoped(source: Snapshot, prefix: String, +from: Nat, +until: Nat, cap: Nat, requires_run: Bool, exclude: Map<&2,Bool>) -> Cohort:
  match source:
    case Snapshot{+start,+cutoff,partial,+rows}:
      +samples = cohort_rows(List.sort(~Action,~by_start,rows),prefix,from,until,requires_run,exclude)
      +count = List.length(&2,Action,samples)
      +complete = S.all([Nat.is_gt(start,0n),Nat.is_le(start,from),Bool.not(partial),Nat.is_lt(List.length(&2,Action,rows),cap)])
      Cohort{S.coverage(Nat.is_eq(cutoff,0n),Nat.is_lt(cutoff,until),Bool.not(complete),False{}),
        cutoff,count,Trend.median(count,doubled_values(samples)),samples}

def cohort_for(source: Snapshot, prefix: String, from: Nat, until: Nat, cap: Nat, exclude: Map<&2,Bool>) -> Cohort:
  cohort_scoped(source,prefix,from,until,cap,True{},exclude)

def codex_session_cohort(source: Snapshot, from: Nat, until: Nat, cap: Nat, exclude: Map<&2,Bool>) -> Cohort:
  cohort_scoped(source,"codex:",from,until,cap,False{},exclude)

def cohort(source: Snapshot, from: Nat, until: Nat, cap: Nat, exclude: Map<&2,Bool>) -> Cohort:
  cohort_for(source,"codex:",from,until,cap,exclude)

def baseline_cohort(+source: Snapshot, until: Nat, cap: Nat) -> Cohort:
  match source:
    case Snapshot{start,_,_,_}: cohort(source,start,until,cap,Map.new(&2,Bool))

def excluded(rows: List<&2,Action>, seen: Map<&2,Bool>) -> Map<&2,Bool>:
  match rows:
    case []: seen
    case row <> rest: excluded(rest,Map.set(&2,Bool,seen,session(row),True{}))

def baseline_sessions(base: Cohort) -> Map<&2,Bool>:
  match base:
    case Cohort{_,_,_,_,rows}: excluded(rows,Map.new(&2,Bool))

def baseline_ready(base: Cohort, expected: Nat, minimum: Nat) -> Bool:
  match base:
    case Cohort{"retained",cutoff,n,_,_}: Bool.and(Nat.is_eq(cutoff,expected),Nat.is_ge(n,minimum))
    case _: False{}

def threshold(observed: Maybe<&2,Nat>, limit: Nat) -> String:
  match observed:
    case Some{twice}: Bool.pick(String,Nat.is_le(twice,Nat.mul(2n,limit)),"met","missed")
    case None{}: "insufficient_session_history"

def decide(coverage: String, enough: Bool, median: Maybe<&2,Nat>, limit: Nat) -> String:
  match coverage:
    case "retained": Bool.pick(String,enough,threshold(median,limit),"insufficient_session_history")
    case "window_open": "pending"
    case "unavailable": "pending"
    case _: "insufficient_session_history"

def verdict(ready: Bool, outcome: Cohort, minimum: Nat, limit: Nat) -> String:
  match ready outcome:
    case True{} Cohort{coverage,_,count,median,_}: decide(coverage,Nat.is_ge(count,minimum),median,limit)
    case _ _: "insufficient_session_history"
