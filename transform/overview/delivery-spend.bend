import Base
import ../activity-spans.bend as S
import ../runtime/json.bend as W
import ../spend/pricing.bend as Price
import ../spend/reconcile.bend as Reconcile
import ../spend/report.bend as Usage
import ../spend/wire.bend as UsageWire
import ../thread-lifecycle.bend as Life

type Target is Data:
  Target{key: String, thread: String, start: Nat, end: Nat, opened: Maybe<&2,Nat>, shared: Bool}

type Run is Data:
  Run{key: String, thread: String, session: String, start: Nat, end: Nat, observedThrough: Nat, complete: Bool}

type Tally is Data:
  Tally{priced: Nat, unpriced: Nat, spend: Nat, beforeOpen: Nat, beforeCount: Nat, gap: Bool, ambiguous: Bool}

type Cost is Data:
  Cost{estimatedUsdNano: Maybe<&2,Nat>, pricedRequests: Nat, unpricedRequests: Nat, status: String, observedBeforeOpen: Maybe<&2,Nat>, observedAfterOpen: Maybe<&2,Nat>}

type Input is Data:
  NoUsage{}
  ObservedUsage{start: Nat, partial: Bool, rows: List<&2,W.InputRow>}

type Compared is Data:
  Compared{start: Maybe<&2,Nat>, partial: Bool, costs: Map<&2,Cost>}

def input(floor: Maybe<&2,Nat>, partial: Bool, rows: List<&2,W.InputRow>) -> Input:
  match floor:
    case Some{at}: ObservedUsage{at,partial,UsageWire.rows(rows)}
    case None{}: NoUsage{}

def unmeasured(status: String) -> Cost:
  Cost{None{},0n,0n,status,None{},None{}}

def read_run(row: S.Evidence, +cutoff: Nat) -> Maybe<&2,Run>:
  match row:
    case S.Evidence{_,"run",_,+thread,+id,+session,_,+status,+stamp,+seen,_,+req,+started,+end,_,_,_,_,_,_}:
      +start = Bool.pick(Nat,Nat.is_gt(started,0n),started,Bool.pick(Nat,Nat.is_gt(req,0n),req,stamp))
      +reported_end = Nat.min(end,cutoff)
      +end_known = Bool.and(Life.terminal(status),Nat.is_lt(start,reported_end))
      +until = Bool.pick(Nat,end_known,reported_end,cutoff)
      +clocked = Bool.and(W.named(session),Nat.is_gt(started,0n))
      +complete = Bool.and(clocked,Bool.and(end_known,Nat.is_ge(cutoff,end)))
      +running = Bool.and(String.eq(status,"running"),Nat.is_eq(end,0n))
      +observed = Bool.and(clocked,Bool.and(running,Bool.and(Nat.is_lt(started,seen),Nat.is_le(seen,cutoff))))
      +through = Bool.pick(Nat,complete,until,Bool.pick(Nat,observed,seen,0n))
      Bool.pick(Maybe<&2,Run>,Bool.and(W.named(thread),Bool.and(W.named(id),Nat.is_lt(start,until))),
        Some{Run{W.key(thread,id),thread,session,start,until,through,complete}},None{})
    case _: None{}

def insert_run(decoded: Maybe<&2,Run>, tail: List<&2,Run>) -> List<&2,Run>:
  match decoded:
    case Some{run}: run <> tail
    case None{}: tail

def named_runs(rows: List<&2,S.Evidence>, +cutoff: Nat) -> List<&2,Run>:
  match rows:
    case []: []
    case row <> rest: insert_run(read_run(row,cutoff),named_runs(rest,cutoff))

def put_run(found: Map<&2,List<&2,Run>> & List<&2,Run>, key: String, run: Run) -> Map<&2,List<&2,Run>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Run>,table,key,run <> prior)

def run_key(run: Run, by_session: Bool) -> String:
  match run:
    case Run{_,thread,session,_,_,_,_}: Bool.pick(String,by_session,session,thread)

def index_runs(rows: List<&2,Run>, +by_session: Bool, +table: Map<&2,List<&2,Run>>) -> Map<&2,List<&2,Run>>:
  match rows:
    case []: table
    case +run <> rest:
      +key = run_key(run,by_session)
      index_runs(rest,by_session,Bool.pick(Map<&2,List<&2,Run>>,W.named(key),
        put_run(Map.get(List<&2,Run>,[],table,key),key,run),table))

def observed_in(rows: List<&2,Run>, +lo: Nat, +hi: Nat) -> Bool:
  match rows:
    case []: False{}
    case Run{_,_,_,start,_,through,_} <> rest:
      Bool.or(Nat.is_lt(Nat.max(start,lo),Nat.min(through,hi)),observed_in(rest,lo,hi))

def unobserved_phase(found: Map<&2,List<&2,Run>> & List<&2,Run>, +lo: Nat, +open: Nat, +hi: Nat) -> Bool:
  match found:
    case (_,+runs):
      +before = Bool.and(Nat.is_lt(lo,open),Bool.not(observed_in(runs,lo,open)))
      +after = Bool.and(Nat.is_lt(open,hi),Bool.not(observed_in(runs,open,hi)))
      Bool.or(before,after)

def newer_target(a: Target, b: Target) -> Bool:
  match a b:
    case Target{x,_,_,+p,_,_} Target{y,_,_,+q,_,_}:
      Bool.or(Nat.is_gt(p,q),Bool.and(Nat.is_eq(p,q),String.is_lt(x,y)))

def recovery_threads(rows: List<&2,Target>, +runs: Map<&2,List<&2,Run>>, +out: List<&2,String>) -> List<&2,String>:
  match rows:
    case []: List.reverse(&2,String,out)
    case Target{_,+thread,lo,hi,Some{open},False{}} <> rest:
      +missing = unobserved_phase(Map.get(List<&2,Run>,[],runs,thread),lo,open,hi)
      recovery_threads(rest,runs,Bool.pick(List<&2,String>,missing,thread <> out,out))
    case _ <> rest: recovery_threads(rest,runs,out)

def missing_run_threads(targets: List<&2,Target>, runs: List<&2,Run>, partial: Bool) -> List<&2,String>:
  match partial:
    case False{}: []
    case True{}:
      recovery_threads(List.sort(~Target,~newer_target,targets),index_runs(runs,False{},Map.new(&2,List<&2,Run>)),[])

def put_target(found: Map<&2,List<&2,Target>> & List<&2,Target>, key: String, target: Target) -> Map<&2,List<&2,Target>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Target>,table,key,target <> prior)

def index_targets(rows: List<&2,Target>, table: Map<&2,List<&2,Target>>) -> Map<&2,List<&2,Target>>:
  match rows:
    case []: table
    case +target <> rest:
      match target:
        case Target{_,+thread,_,_,_,_}:
          index_targets(rest,put_target(Map.get(List<&2,Target>,[],table,thread),thread,target))

def inside(+at: Nat, start: Nat, end: Nat) -> Bool:
  Bool.and(Nat.is_ge(at,start),Nat.is_lt(at,end))

def at_time(rows: List<&2,Run>, +at: Nat) -> List<&2,Run>:
  match rows:
    case []: []
    case +run <> rest:
      match run:
        case Run{_,_,_,start,end,_,_}:
          +tail = at_time(rest,at)
          Bool.pick(List<&2,Run>,inside(at,start,end),run <> tail,tail)

def empty() -> Tally:
  Tally{0n,0n,0n,0n,0n,False{},False{}}

def add(tally: Tally, decision: Reconcile.Decision, +before: Bool, exact: Bool) -> Tally:
  match tally decision exact:
    case tally Reconcile.Repeated{} _: tally
    case Tally{paid,unknown,cost,prior,n,gap,_} _ False{}: Tally{paid,unknown,cost,prior,n,gap,True{}}
    case Tally{paid,unknown,cost,prior,n,gap,ambiguous} Reconcile.Count{Price.Estimated{+amount},missing} True{}:
      Tally{Nat.add(paid,1n),unknown,Nat.add(cost,amount),Nat.add(prior,Bool.pick(Nat,before,amount,0n)),Nat.add(n,Bool.pick(Nat,before,1n,0n)),Bool.or(gap,missing),ambiguous}
    case Tally{paid,unknown,cost,prior,n,gap,ambiguous} _ True{}:
      Tally{paid,Nat.add(unknown,1n),cost,prior,n,gap,ambiguous}

def put_tally(found: Map<&2,Tally> & Tally, key: String, decision: Reconcile.Decision, before: Bool, exact: Bool) -> Map<&2,Tally>:
  match found:
    case (table,prior): Map.set(&2,Tally,table,key,add(prior,decision,before,exact))

def before_open(opened: Maybe<&2,Nat>, at: Nat) -> Bool:
  match opened:
    case Some{clock}: Nat.is_lt(at,clock)
    case None{}: False{}

def has_open(opened: Maybe<&2,Nat>) -> Bool:
  match opened:
    case Some{_}: True{}
    case None{}: False{}

def targets_at(rows: List<&2,Target>, +run: String, +at: Nat, +decision: Reconcile.Decision, +exact: Bool,
    +table: Map<&2,Tally>) -> Map<&2,Tally>:
  match rows:
    case []: table
    case Target{key,_,start,end,opened,shared} <> rest:
      +id = W.key(key,run)
      targets_at(rest,run,at,decision,exact,Bool.pick(Map<&2,Tally>,inside(at,start,end),
        put_tally(Map.get(Tally,empty(),table,id),id,decision,before_open(opened,at),Bool.and(exact,Bool.not(shared))),table))

def in_run(found: Map<&2,List<&2,Target>> & List<&2,Target>, run: String, at: Nat, decision: Reconcile.Decision,
    exact: Bool, table: Map<&2,Tally>) -> Map<&2,Tally>:
  match found:
    case (_,targets): targets_at(targets,run,at,decision,exact,table)

def credit(rows: List<&2,Run>, +unique: Bool, +at: Nat, +decision: Reconcile.Decision,
    +targets: Map<&2,List<&2,Target>>, table: Map<&2,Tally>) -> Map<&2,Tally>:
  match rows:
    case []: table
    case Run{key,thread,_,_,_,through,_} <> rest:
      credit(rest,unique,at,decision,targets,in_run(Map.get(List<&2,Target>,[],targets,thread),key,at,decision,
        Bool.and(unique,Nat.is_lt(at,through)),table))

def observe(found: Map<&2,List<&2,Run>> & List<&2,Run>, +at: Nat, decision: Reconcile.Decision,
    targets: Map<&2,List<&2,Target>>, table: Map<&2,Tally>) -> Map<&2,Tally>:
  match found:
    case (_,+runs):
      +matching = at_time(runs,at)
      credit(matching,Nat.is_eq(List.length(&2,Run,matching),1n),at,decision,targets,table)

def tally(rows: List<&2,Usage.Sample>, +sessions: Map<&2,List<&2,Run>>, +targets: Map<&2,List<&2,Target>>,
    totals: Map<&2,Tally>) -> Map<&2,Tally>:
  match rows:
    case []: totals
    case Usage.Sample{session,at,_,_,decision,_,_,_,_,_} <> rest:
      tally(rest,sessions,targets,observe(Map.get(List<&2,Run>,[],sessions,session),at,decision,targets,totals))

def combine(total: Tally, current: Tally, exact: Bool) -> Tally:
  match total current:
    case Tally{p,u,c,b,n,g,a} Tally{+priced,unknown,cost,before,before_count,gap,ambiguous}:
      +incomplete = Bool.or(gap,Bool.or(Nat.is_eq(priced,0n),Bool.not(exact)))
      Tally{Nat.add(p,priced),Nat.add(u,unknown),Nat.add(c,cost),Nat.add(b,before),Nat.add(n,before_count),Bool.or(g,incomplete),Bool.or(a,ambiguous)}

def add_run(found: Map<&2,Tally> & Tally, current: Tally, exact: Bool) -> Tally:
  match found:
    case (_,observed): combine(current,observed,exact)

def total(rows: List<&2,Run>, +pr: String, +lo: Nat, +hi: Nat, +table: Map<&2,Tally>, +out: Tally) -> Tally:
  match rows:
    case []: out
    case Run{key,_,_,start,end,_,complete} <> rest:
      +overlap = Nat.is_lt(Nat.max(start,lo),Nat.min(end,hi))
      total(rest,pr,lo,hi,table,Bool.pick(Tally,overlap,
        add_run(Map.get(Tally,empty(),table,W.key(pr,key)),out,complete),out))

def result(tally: Tally, opened: Maybe<&2,Nat>, +shared: Bool, +partial: Bool) -> Cost:
  match tally:
    case Tally{+priced,+unknown,+amount,+before,+before_count,+gap,ambiguous}:
      +conflicted = Bool.or(shared,ambiguous)
      +status = Bool.pick(String,conflicted,"ambiguous",
        Bool.pick(String,Nat.is_eq(Nat.add(priced,unknown),0n),"missing-usage",
          Bool.pick(String,Bool.or(partial,Bool.or(gap,Nat.is_gt(unknown,0n))),"partial-usage","measured")))
      +complete = String.eq(status,"measured")
      +phase_known = Bool.and(Bool.not(conflicted),has_open(opened))
      Cost{Bool.pick(Maybe<&2,Nat>,complete,Some{amount},None{}),priced,unknown,status,
        Bool.pick(Maybe<&2,Nat>,Bool.and(phase_known,Bool.or(complete,Nat.is_gt(before_count,0n))),Some{before},None{}),
        Bool.pick(Maybe<&2,Nat>,Bool.and(phase_known,Bool.or(complete,Nat.is_gt(priced,before_count))),Some{Nat.sub(amount,before)},None{})}

def settle(found: Map<&2,List<&2,Run>> & List<&2,Run>, pr: String, start: Nat, end: Nat, opened: Maybe<&2,Nat>, shared: Bool, partial: Bool,
    table: Map<&2,Tally>) -> Cost:
  match found:
    case (_,runs): result(total(runs,pr,start,end,table,empty()),opened,shared,partial)

def results(rows: List<&2,Target>, +runs: Map<&2,List<&2,Run>>, +floor: Nat, +partial: Bool, +totals: Map<&2,Tally>,
    costs: Map<&2,Cost>) -> Map<&2,Cost>:
  match rows:
    case []: costs
    case Target{+key,thread,+start,end,opened,shared} <> rest:
      +value = settle(Map.get(List<&2,Run>,[],runs,thread),key,start,end,opened,shared,Bool.or(partial,Nat.is_lt(start,floor)),totals)
      results(rest,runs,floor,partial,totals,Map.set(&2,Cost,costs,key,value))

def aggregate(found: Usage.Report, +targets: List<&2,Target>, +runs: List<&2,Run>) -> Compared:
  match found:
    case Usage.Report{+start,_,+partial,_,_,samples}:
      +totals = tally(samples,index_runs(runs,True{},Map.new(&2,List<&2,Run>)),
        index_targets(targets,Map.new(&2,List<&2,Target>)),Map.new(&2,Tally))
      Compared{Some{start},partial,results(targets,index_runs(runs,False{},Map.new(&2,List<&2,Run>)),
        start,partial,totals,Map.new(&2,Cost))}

def missing(rows: List<&2,Target>, costs: Map<&2,Cost>) -> Map<&2,Cost>:
  match rows:
    case []: costs
    case Target{key,_,_,_,_,shared} <> rest:
      missing(rest,Map.set(&2,Cost,costs,key,unmeasured(Bool.pick(String,shared,"ambiguous","missing-usage"))))

def analyze(input: Input, +cutoff: Nat, targets: List<&2,Target>, runs: List<&2,Run>) -> Compared:
  match input:
    case NoUsage{}: Compared{None{},True{},missing(targets,Map.new(&2,Cost))}
    case ObservedUsage{floor,partial,rows}:
      aggregate(Usage.report(floor,cutoff,partial,rows),targets,runs)
