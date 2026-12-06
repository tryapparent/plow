import Base
import ../runtime/json.bend as W
import ../activity-ci.bend as Link
import ./delivery-waits.bend as Wait
import ./delivery-spend.bend as Spend
import ./activity-input.bend as Input
import ./delivery-cycle/cohorts.bend as C
import ./delivery-cycle/plant.bend as Plant
import ./delivery-cycle/ownership.bend as Ownership
import ./delivery-cycle/run-wire.bend as RunWire
import ./delivery-cycle/spend-runs.bend as SpendRuns
import ../activity-spans.bend as S

type PullRequest is Data:
  PullRequest{repository: String, prNumber: String, openedMs: Maybe<&2,Nat>, mergedMs: Nat, mergeSha: String}

type Start is Data:
  Unknown{}
  Observed{thread: String, at: Nat}
  Disputed{thread: String}
  ConflictingOwner{}

type Inputs is Data:
  Inputs{links: Ownership.Associations, starts: Map<&2,Start>}

type Report is Data:
  Report{revision: String, threadWindowStartMs: Nat, threadPartial: Bool, samples: List<&2,C.Cycle>,
    comparisons: List<&2,C.Comparison>, usageSessions: List<&2,String>, missingStartThreads: List<&2,String>,
    missingRunThreads: List<&2,String>, usageWindowStartMs: Maybe<&2,Nat>, usagePartial: Bool, plant: List<&2,Plant.Report>,
    spendEstimates: Map<&2,Plant.SpendEstimate>}

def same_run(prior: Start, +thread: String, +at: Nat) -> Start:
  match prior:
    case Unknown{}: Observed{thread,at}
    case Observed{+other,old}:
      Bool.pick(Start,String.eq(thread,other),
        Bool.pick(Start,Nat.is_eq(old,at),Observed{thread,at},Disputed{thread}),ConflictingOwner{})
    case Disputed{other}: Bool.pick(Start,String.eq(thread,other),Disputed{thread},ConflictingOwner{})
    case ConflictingOwner{}: ConflictingOwner{}

def insert_start(found: Map<&2,Start> & Start, id: String, thread: String, at: Nat) -> Map<&2,Start>:
  match found:
    case (table,prior): Map.set(&2,Start,table,id,same_run(prior,thread,at))

def run_start(parsed: Maybe<&2,Nat>, +id: String, +thread: String, +cutoff: Nat,
    +starts: Map<&2,Start>) -> Map<&2,Start>:
  match parsed:
    case Some{+at}:
      +valid = Bool.and(W.named(id),Bool.and(W.named(thread),Bool.and(Nat.is_gt(at,0n),Nat.is_lt(at,cutoff))))
      Bool.pick(Map<&2,Start>,valid,insert_start(Map.get(Start,Unknown{},starts,id),id,thread,at),starts)
    case None{}: starts

def ingest(kind: String, +row: W.Value, cutoff: Nat, inputs: Inputs) -> Inputs:
  match kind inputs:
    case "t3_pr_link" Inputs{links,starts}: Inputs{Ownership.link(row,links),starts}
    case "codex_pr_link" Inputs{links,starts}: Inputs{Ownership.link(row,links),starts}
    case "t3_activity_run" Inputs{links,starts}:
      Inputs{links,run_start(W.clock(W.at(row,"run"),"startedMs"),W.field(row,"eventId"),W.field(row,"threadKey"),cutoff,starts)}
    case _ inputs: inputs

def accepts(source: String, kind: String) -> Bool:
  match source kind:
    case "codex_history" "codex_pr_link": True{}
    case "t3_history" "t3_pr_link": True{}
    case "t3_history" "t3_activity_run": True{}
    case _ _: False{}

def read_rows(rows: List<&2,W.InputRow>, +cutoff: Nat, +inputs: Inputs) -> Inputs:
  match rows:
    case []: inputs
    case W.InputRow{_,+envelope} <> rest:
      +row = W.at(envelope,"record")
      +source = W.field(W.at(W.at(envelope,"reference"),"labels"),"plow_source")
      +kind = W.field(row,"kind")
      +admitted = Bool.and(accepts(source,kind),
        RunWire.observed_by(row,W.rows(W.at(envelope,"runObservations")),cutoff))
      read_rows(rest,cutoff,Bool.pick(Inputs,admitted,ingest(kind,row,cutoff,inputs),inputs))

def earliest(prior: Start, +thread: String, at: Nat) -> Start:
  match prior:
    case Unknown{}: Observed{thread,at}
    case Observed{_,old}: Observed{thread,Nat.min(old,at)}
    case _: prior

def add_start(found: Map<&2,Start> & Start, +thread: String, at: Nat) -> Map<&2,Start>:
  match found:
    case (table,prior): Map.set(&2,Start,table,thread,earliest(prior,thread,at))

def thread_starts(rows: List<&2,Start>, table: Map<&2,Start>) -> Map<&2,Start>:
  match rows:
    case []: table
    case Observed{+thread,at} <> rest:
      thread_starts(rest,add_start(Map.get(Start,Unknown{},table,thread),thread,at))
    case Disputed{+thread} <> rest: thread_starts(rest,Map.set(&2,Start,table,thread,Disputed{thread}))
    case _ <> rest: thread_starts(rest,table)

def missing(pr: PullRequest, thread: Maybe<&2,String>, +status: String) -> C.Cycle:
  match pr:
    case PullRequest{repo,number,opened,merged,head}:
      C.Cycle{repo,number,opened,merged,thread,None{},None{},None{},None{},status,C.Phases{None{},None{}},Spend.unmeasured(status),head}

def phases(opened: Maybe<&2,Nat>, +thread: String, +start: Nat, merged: Nat, total_wait: Nat,
    waits: Map<&2,List<&2,Wait.Interval>>) -> C.Phases:
  match opened:
    case None{}: C.Phases{None{},None{}}
    case Some{+at}:
      +before_wait = Wait.elapsed(waits,thread,start,at)
      C.Phases{Some{Nat.sub(Nat.sub(at,start),before_wait)},
        Some{Nat.sub(Nat.sub(merged,at),Nat.sub(total_wait,before_wait))}}

def timed(valid: Bool, +pr: PullRequest, +thread: String, +at: Nat, +waits: Wait.Waits) -> C.Cycle:
  match valid pr waits:
    case False{} pr _: missing(pr,Some{thread},"missing-start")
    case True{} PullRequest{repo,number,opened,+merged,head} Wait.Waits{human,unknown}:
      +elapsed = Nat.sub(merged,at)
      +waiting = Wait.elapsed(human,thread,at,merged)
      +complete = Nat.is_eq(Wait.elapsed(unknown,thread,at,merged),0n)
      C.Cycle{repo,number,opened,merged,Some{thread},Some{at},Some{elapsed},
        Bool.pick(Maybe<&2,Nat>,complete,Some{waiting},None{}),
        Bool.pick(Maybe<&2,Nat>,complete,Some{Nat.sub(elapsed,waiting)},None{}),
        Bool.pick(String,complete,"measured","partial-human-wait"),
        Bool.pick(C.Phases,complete,phases(opened,thread,at,merged,waiting,human),C.Phases{None{},None{}}),
        Spend.unmeasured("missing-usage"),head}

def clock_or(clock: Maybe<&2,Nat>, fallback: Nat) -> Nat:
  match clock:
    case Some{at}: at
    case None{}: fallback

def start_in_window(found: Map<&2,Nat> & Nat, floor: Nat) -> Bool:
  match found:
    case (_,+created): Bool.or(Nat.is_eq(created,0n),Nat.is_ge(created,floor))

def linked_timing(found: Map<&2,Start> & Start, +pr: PullRequest, +thread: String, +floor: Nat,
    created: Map<&2,Nat>, waits: Wait.Waits) -> C.Cycle:
  match found pr:
    case (_,Observed{_,+at}) PullRequest{_,_,opened,merged,_}:
      +inside = Bool.and(Nat.is_ge(at,floor),Nat.is_le(at,clock_or(opened,merged)))
      timed(Bool.and(inside,start_in_window(Map.get(Nat,0n,created,thread),floor)),pr,thread,at,waits)
    case (_,Disputed{_}) pr: missing(pr,Some{thread},"ambiguous")
    case _ pr: missing(pr,Some{thread},"missing-start")

def cycle(pr: PullRequest, bound: Link.Link, starts: Map<&2,Start>, floor: Nat, created: Map<&2,Nat>,
    waits: Wait.Waits) -> C.Cycle:
  match pr bound:
    case _ Link.Unlinked{}: missing(pr,None{},"unlinked")
    case _ Link.Ambiguous{}: missing(pr,None{},"ambiguous")
    case _ Link.Linked{+thread}:
      linked_timing(Map.get(Start,Unknown{},starts,thread),pr,thread,floor,created,waits)

def samples(rows: List<&2,PullRequest>, +links: Map<&2,Link.Link>, +creators: Map<&2,Link.Link>, +starts: Map<&2,Start>, +floor: Nat,
    +created: Map<&2,Nat>, +waits: Wait.Waits) -> List<&2,C.Cycle>:
  match rows:
    case []: []
    case +pr <> rest:
      match pr:
        case PullRequest{repo,number,_,_,_}:
          +key = W.key(repo,number)
          +bound = Ownership.owner(Link.binding(Map.get(Link.Link,Link.Unlinked{},creators,key)),
            Link.binding(Map.get(Link.Link,Link.Unlinked{},links,key)))
          cycle(pr,bound,starts,floor,created,waits) <> samples(rest,links,creators,starts,floor,created,waits)

def shared(found: Map<&2,Link.Link> & Link.Link) -> Bool:
  match found:
    case (_,Link.Ambiguous{}): True{}
    case _: False{}

def targets(rows: List<&2,C.Cycle>, +threads: Map<&2,Link.Link>, +from: Nat, +end: Nat) -> List<&2,Spend.Target>:
  match rows:
    case []: []
    case C.Cycle{repo,number,opened,+merged,Some{+thread},Some{at},_,_,_,_,_,_,_} <> rest:
      +tail = targets(rest,threads,from,end)
      Bool.pick(List<&2,Spend.Target>,C.inside(merged,from,end),
        Spend.Target{W.key(repo,number),thread,at,merged,opened,shared(Map.get(Link.Link,Link.Unlinked{},threads,thread))} <> tail,tail)
    case _ <> rest: targets(rest,threads,from,end)

def spend_result(found: Map<&2,Spend.Cost> & Spend.Cost) -> Spend.Cost:
  match found:
    case (_,value): value

def credited(rows: List<&2,C.Cycle>, +costs: Map<&2,Spend.Cost>) -> List<&2,C.Cycle>:
  match rows:
    case []: []
    case C.Cycle{+repo,+number,opened,merged,thread,started,elapsed,wait,adjusted,status,phases,prior,head} <> rest:
      +cost = spend_result(Map.get(Spend.Cost,prior,costs,W.key(repo,number)))
      C.Cycle{repo,number,opened,merged,thread,started,elapsed,wait,adjusted,status,phases,cost,head} <> credited(rest,costs)

type Bounds is Data:
  Bounds{lo: Nat, hi: Nat}

def insert_bounds(found: Map<&2,List<&2,Bounds>> & List<&2,Bounds>, key: String, range: Bounds) -> Map<&2,List<&2,Bounds>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Bounds>,table,key,range <> prior)

def cycle_bounds(rows: List<&2,Spend.Target>, table: Map<&2,List<&2,Bounds>>) -> Map<&2,List<&2,Bounds>>:
  match rows:
    case []: table
    case Spend.Target{_,+thread,at,merged,_,False{}} <> rest:
      cycle_bounds(rest,insert_bounds(Map.get(List<&2,Bounds>,[],table,thread),thread,Bounds{at,merged}))
    case _ <> rest: cycle_bounds(rest,table)

def overlap(bounds: List<&2,Bounds>, +a: Nat, +b: Nat) -> Bool:
  match bounds:
    case []: False{}
    case Bounds{lo,hi} <> rest:
      Bool.or(Nat.is_lt(Nat.max(a,lo),Nat.min(b,hi)),overlap(rest,a,b))

def eligible(found: Map<&2,List<&2,Bounds>> & List<&2,Bounds>, start: Nat, end: Nat) -> Bool:
  match found:
    case (_,bounds): overlap(bounds,start,end)

def session_map(rows: List<&2,SpendRuns.Run>, +cycles: Map<&2,List<&2,Bounds>>, +selected: Map<&2,String>) -> Map<&2,String>:
  match rows:
    case []: selected
    case SpendRuns.Run{_,thread,+session,start,_,through,_} <> rest:
      +valid = Bool.and(W.named(session),eligible(Map.get(List<&2,Bounds>,[],cycles,thread),start,through))
      session_map(rest,cycles,Bool.pick(Map<&2,String>,valid,Map.set(&2,String,selected,session,session),selected))

def usage_sessions(rows: List<&2,Spend.Target>, runs: List<&2,SpendRuns.Run>) -> List<&2,String>:
  +cycles = cycle_bounds(rows,Map.new(&2,List<&2,Bounds>))
  List.sort(~String,~String.is_lt,Map.values(&2,String,session_map(runs,cycles,Map.new(&2,String))))

def report_compared(+rows: List<&2,C.Cycle>, +end: Nat, +floor: Nat, +t3_partial: Bool, +partial: Bool,
    +start: Nat, +split: Nat, sessions: List<&2,String>, missing_runs: List<&2,String>, costs: Spend.Compared) -> Report:
  match costs:
    case Spend.Compared{usage_start,+usage_partial,+values}:
      +enriched = credited(rows,values)
      Report{"t3-start-to-pr-merge-7d-v2",floor,t3_partial,enriched,
        C.compare_rows(enriched,start,split,end,
          Bool.or(Bool.or(partial,t3_partial),Nat.is_gt(floor,start)),usage_partial),sessions,C.recovery_threads(enriched,floor),missing_runs,
        usage_start,usage_partial,
        Plant.report(rows,values),Plant.spend_estimates(enriched,values,Bool.or(partial,t3_partial))}

def report_for(+rows: List<&2,C.Cycle>, +cutoff: Nat, +end: Nat, +floor: Nat, +t3_partial: Bool, partial: Bool,
    +runs: List<&2,S.Evidence>, threads: Map<&2,Link.Link>, usage: Spend.Input) -> Report:
  +split = Nat.sub(end,604800000n)
  +start = Nat.sub(split,604800000n)
  +selected = List.append(&2,Spend.Target,targets(rows,threads,floor,cutoff),Plant.targets(rows))
  +execution = SpendRuns.named_runs(runs,cutoff)
  report_compared(rows,end,floor,t3_partial,partial,start,split,usage_sessions(selected,execution),
    Spend.missing_run_threads(selected,execution,t3_partial),Spend.analyze(usage,cutoff,selected,execution))

def native_starts(rows: List<&2,S.Evidence>, +cutoff: Nat, +starts: Map<&2,Start>) -> Map<&2,Start>:
  match rows:
    case []: starts
    case S.Evidence{"codex_history","run",id,thread,_,_,_,_,_,_,_,_,at,_,_,_,_,_,_,_} <> rest:
      native_starts(rest,cutoff,run_start(Some{at},id,thread,cutoff,starts))
    case _ <> rest: native_starts(rest,cutoff,starts)

def linked_report(inputs: Inputs, lifecycle: Wait.Lifecycle, +cutoff: Nat, end: Nat, +floor: Nat, partial: Bool,
    requests: List<&2,PullRequest>, usage: Spend.Input) -> Report:
  match inputs lifecycle:
    case Inputs{Ownership.Associations{links,creators,threads,created},starts} Wait.Lifecycle{+runs,waits,thread_partial}:
      +indexed = native_starts(runs,cutoff,starts)
      report_for(samples(requests,links,creators,thread_starts(Map.values(&2,Start,indexed),Map.new(&2,Start)),floor,created,waits),
        cutoff,end,floor,thread_partial,partial,runs,threads,usage)

def report(+cutoff: Nat, end: Nat, floor: Nat, t3_partial: Bool, partial: Bool,
    requests: List<&2,PullRequest>, +rows: List<&2,W.InputRow>, usage: Spend.Input) -> Report:
  linked_report(read_rows(rows,cutoff,Inputs{Ownership.empty(),Map.new(&2,Start)}),Wait.read(rows,cutoff,t3_partial),
    cutoff,end,floor,partial,requests,usage)
