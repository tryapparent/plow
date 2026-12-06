import Base
import ./activity-spans.bend as S
import ./critical-path/main.bend as Critical
import ./critical-path/ci-waits.bend as Waits
import ./critical-path/wait-targets.bend as Targets
import ./critical-path/wait-ci.bend as WaitCI
import ./thread-command-links.bend as Link
import ./runtime/json.bend as W
import ./runtime/pair.bend as P
import ./runtime/transform-v1.bend as V
import ./thread-trace/command-stages.bend as Stages
import ./thread-trace/spend/run-bindings.bend as Bindings
import ./thread-trace/timing-gaps.bend as Gaps
import ./thread-trace/projection/intervals.bend as Project

type ThreadTrace is Data:
  ThreadTrace{threadKey: String, spans: List<&2, Link.Span>, gaps: Gaps.TimingGaps, commandStages: List<&2,Stages.Entry>}

type PublishedThread is Data:
  PublishedThread{threadKey: String, spans: List<&2,Link.Span>, unknown: Nat, criticalPath: List<&2,Critical.Interval>, timingGaps: List<&2,Gaps.TimingGap>,
    timingGapWindows: List<&2,Gaps.GapBounds>, commandStages: List<&2,Stages.Entry>, spendParts: List<&2,Critical.Interval>,
    timingGapOrigins: List<&2,Gaps.Scope>}

type PreparedRows is Data:
  PreparedRows{runs: List<&2,S.Evidence>, rows: List<&2,S.Evidence>, partial: Bool, ciPartial: Bool,
    context: Map<&2,List<&2,S.Evidence>>, bindingRuns: List<&2,S.Evidence>}

type Publication is Data:
  Publication{version: Nat, windowStartMs: Nat, cutoffMs: Nat, partial: Bool, ciPartial: Bool,
    unlinkedCodex: Nat, threads: List<&2,PublishedThread>, runBindings: List<&2,Bindings.Binding>}

type Timelines is Data:
  Timelines{threads: Map<&2,ThreadTrace>, unlinked: Nat}

type Session is Data:
  Session{owner: P.TextClaim, runs: List<&2,S.Evidence>}

def record_row(entry: Map<&2,ThreadTrace> & ThreadTrace, +row: S.Evidence, +lo: Nat, +hi: Nat) -> Map<&2,ThreadTrace>:
  match entry:
    case (table, ThreadTrace{+key,spans,gaps,stages}):
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,Project.project(row,lo,hi,spans),
        Gaps.add_row(gaps,row,lo,hi),Stages.ci_stages(row,lo,hi,stages)})

def collect(rows: List<&2,S.Evidence>, +lo: Nat, +hi: Nat, +table: Map<&2,ThreadTrace>) -> Map<&2,ThreadTrace>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,_,_,+key,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          collect(rest,lo,hi,Bool.pick(Map<&2,ThreadTrace>,W.named(key),
            record_row(Map.get(ThreadTrace,ThreadTrace{key,[],Gaps.empty(),[]},table,key),row,lo,hi),table))

def record_session(found: Map<&2,Session> & Session, +session: String, thread: String, row: S.Evidence) -> Map<&2,Session>:
  match found:
    case (table, Session{prior,runs}):
      Map.set(&2,Session,table,session,Session{P.text_claim(prior,thread),row <> runs})

def sessions(rows: List<&2,S.Evidence>, +table: Map<&2,Session>) -> Map<&2,Session>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,_,_,+thread,_,+session,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          sessions(rest,Bool.pick(Map<&2,Session>,Bool.and(W.named(thread),W.named(session)),
            record_session(Map.get(Session,Session{P.Absent{},[]},table,session),session,thread,row),table))

def codex_span(+key: String, +session: String, +invocation: String, start: P.Claim, end: P.Claim, conflict: Bool,
    name_claim: P.TextClaim, +input_claim: P.Preview, match_claim: P.TextClaim, actions: P.TextClaim, request: P.TextClaim,
    rows: List<&2,S.Evidence>, +from: Nat, +to: Nat, entry: Map<&2,ThreadTrace> & ThreadTrace) -> Map<&2,ThreadTrace>:
  match start end conflict entry:
    case P.Known{+a} P.Known{+b} False{} Tuple{table, ThreadTrace{_,spans,gaps,+stages}}:
      +id = String.concat(["codex:",W.key(session,invocation)])
      +tool = P.text_value(name_claim)
      +has_tool = W.named(tool)
      +input = Bool.pick(String,has_tool,P.preview_value(input_claim),"")
      +outline = Bool.pick(String,has_tool,P.preview_stages(input_claim),"")
      +placed = Project.add(Link.codex_command(id,invocation,a,b,tool,input,outline,P.fingerprint_value(match_claim),
        P.text_value(actions),P.text_value(request),rows,to),from,to,spans)
      +attached = Stages.attach(S.touches_window(a,b,from,to),id,outline,input_claim,stages)
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,placed,
        Gaps.add_codex(gaps,False{},P.Known{a},P.Known{b}),attached})
    case start end conflict Tuple{table, ThreadTrace{_,spans,gaps,stages}}:
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,spans,
        Gaps.add_codex(gaps,conflict,start,end),stages})

def codex_bound(found: Map<&2,Session> & Session, call: P.Call, from: Nat, to: Nat, out: Timelines) -> Timelines:
  match found call out:
    case Tuple{_, Session{P.AssertedText{+key},runs}} P.Call{P.Identity{_,session,invocation},_,_,_,_,a,b,_,conflict,_,_,name,input,match_claim,request,_,_,actions} Timelines{table,unlinked}:
      Timelines{codex_span(key,session,invocation,a,b,conflict,name,input,match_claim,actions,request,runs,from,to,
        Map.get(ThreadTrace,ThreadTrace{key,[],Gaps.empty(),[]},table,key)),unlinked}
    case _ _ Timelines{table,unlinked}: Timelines{table,Nat.add(unlinked,1n)}

def codex_call(+call: P.Call, owners: Map<&2,Session>, +from: Nat, +to: Nat, +out: Timelines) -> Timelines:
  match call:
    case P.Call{P.Identity{_,session,_},_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
      Bool.pick(Timelines,V.visible(call,from,to),
        codex_bound(Map.get(Session,Session{P.Absent{},[]},owners,session),call,from,to,out),out)

def codex_calls(rows: List<&2,P.Call>, +owners: Map<&2,Session>, +from: Nat, +to: Nat, +out: Timelines) -> Timelines:
  match rows:
    case []: out
    case call <> rest: codex_calls(rest,owners,from,to,codex_call(call,owners,from,to,out))

def pair_codex(input: V.Input, from: Nat, to: Nat) -> List<&2,P.Call>:
  match input:
    case V.Input{rows,index,_,_,_,_}: P.calls(rows,index,from,to)

def finish_thread(key: String, gaps: Gaps.TimingGaps, +stages: List<&2,Stages.Entry>,
    value: Targets.WaitProjection, credit_running: Bool, context: Map<&2,List<&2,S.Evidence>>, +from: Nat, +to: Nat) -> PublishedThread:
  match gaps value:
    case Gaps.TimingGaps{unknown,reasons,+windows} Targets.WaitProjection{+trace,path}:
      +eligible = Waits.path_spans(Critical.eligible_spans(trace,credit_running,[]))
      +extra = WaitCI.bindings(trace,context,Map.new(&2,WaitCI.Phase))
      +spans = WaitCI.context_spans(~Project.contextual,extra,from,to,trace)
      +entries = Stages.context_stages(extra,from,to,stages)
      PublishedThread{key,spans,unknown,Stages.intervals(entries,path,eligible,spans),
        Map.values(&2,Gaps.TimingGap,reasons),Gaps.windows(windows),Stages.compound(entries,[]),
        Stages.spend_parts(stages,trace),Gaps.origins(windows)}

def finalize(rows: List<&2,ThreadTrace>, +facts: Targets.WaitIndex, +credit_running: Bool, +context: Map<&2,List<&2,S.Evidence>>, +from: Nat, +to: Nat, +out: List<&2,PublishedThread>) -> List<&2,PublishedThread>:
  match rows:
    case []: List.reverse(&2,PublishedThread,out)
    case ThreadTrace{_,[],Gaps.TimingGaps{0n,_,_},_} <> rest: finalize(rest,facts,credit_running,context,from,to,out)
    case ThreadTrace{key,spans,gaps,stages} <> rest:
      finalize(rest,facts,credit_running,context,from,to,finish_thread(key,gaps,stages,Targets.project(Link.link(spans),facts),credit_running,context,from,to) <> out)

def report(result: Timelines, facts: Targets.WaitIndex, credit_running: Bool, +from: Nat, +to: Nat, partial: Bool, ci_partial: Bool,
    context: Map<&2,List<&2,S.Evidence>>, bindings: List<&2,Bindings.Binding>) -> Publication:
  match result:
    case Timelines{table,unlinked}:
      Publication{1n,from,to,partial,ci_partial,unlinked,finalize(Map.values(&2,ThreadTrace,table),facts,credit_running,context,from,to,[]),bindings}

def publication(prepared: PreparedRows, +calls: List<&2,P.Call>, +from: Nat, +to: Nat, credit_running: Bool) -> Publication:
  match prepared:
    case PreparedRows{runs,rows,+partial,ci_partial,context,binding_runs}:
      +result = codex_calls(calls,sessions(runs,Map.new(&2,Session)),from,to,Timelines{collect(rows,from,to,Map.new(&2,ThreadTrace)),0n})
      report(result,Targets.index(calls),credit_running,from,to,partial,ci_partial,context,
        Bindings.covered(partial,binding_runs,from,to))
