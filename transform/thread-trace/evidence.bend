import Base
import ./execution.bend as Execution
import ./spend/run-bindings.bend as Bindings
import ../activity.bend as A
import ../activity-ci.bend as CI
import ../activity-spans.bend as S
import ../thread-trace.bend as Trace
import ../thread-lifecycle.bend as Life
import ../runtime/json.bend as W
import ../runtime/transform-v1.bend as V
import ../critical-path/ci-waits.bend as Waits
import ../critical-path/wait-ci.bend as WaitCI
import ../runtime/pair.bend as Pair
import ../overview/delivery-cycle/native-runs.bend as Native
import ../overview/activity-input.bend as Input

def legacy_sessions(rows: List<&2,A.Receipt>, +sessions: Set) -> Set:
  match rows:
    case []: sessions
    case A.Current{S.Evidence{"t3_history","run",_,_,_,session,_,_,_,_,_,_,_,_,_,_,_,_,_,_},_,_} <> rest:
      legacy_sessions(rest,Set.add(sessions,session))
    case _ <> rest: legacy_sessions(rest,sessions)

def legacy_linked(found: Set & Bool) -> Bool:
  match found:
    case (_,value): value

def unmatched_links(rows: List<&2,S.Evidence>, +legacy: Set, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case S.Evidence{_,_,_,_,_,session,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          unmatched_links(rest,legacy,Bool.pick(List<&2,S.Evidence>,legacy_linked(Set.has(legacy,session)),out,row <> out))

def prepare_trace_rows(indexed: A.Indexed, disputed_attempts: List<&2,S.Evidence>,
    partial: Bool, t3_partial: Bool, +ci_partial: Bool, execution: Execution.History, observed_runs: Map<&2,A.Receipt>,
    +cutoff: Nat, legacy: Set) -> Trace.PreparedRows & Nat:
  match indexed:
    case A.Indexed{+rows,+conflicts,lifecycle_disputed,ci_disputed,ownership_disputed}:
      +incomplete = Bool.or(partial,Nat.is_gt(conflicts,0n))
      +ci_gap = Bool.or(ci_partial,ci_disputed)
      +ownership_gap = Bool.or(ci_partial,ownership_disputed)
      +t3_gap = Bool.or(t3_partial,lifecycle_disputed)
      +attempts = A.classifiers(rows,"github_actions_attempt")
      links = S.concat(~S.Evidence,[A.classifiers(rows,"t3_ci_link"),A.classifiers(rows,"t3_pr_link"),
        unmatched_links(A.classifiers(rows,"codex_pr_link"),legacy,[])])
      +ci_rows = S.concat(~S.Evidence,[attempts,A.classifiers(rows,"github_actions_job"),A.classifiers(rows,"github_actions_step")])
      witnesses = S.concat(~S.Evidence,[attempts,disputed_attempts])
      +owners = CI.attempt_links(witnesses,links,Map.new(&2,CI.Link))
      +ci = Bool.pick(List<&2,S.Evidence>,ownership_gap,[],CI.joined(ci_rows,owners,[]))
      +context = Bool.pick(Map<&2,List<&2,S.Evidence>>,ownership_gap,Map.new(&2,List<&2,S.Evidence>),WaitCI.index(ci_rows,attempts,owners))
      +runs = A.classifiers(rows,"run")
      +triggers = Life.trigger_rows(rows,[])
      +gaps = Waits.gaps(Life.intervals(runs,triggers,t3_gap),
        Waits.index(A.classifiers(rows,"t3_pr_watch_result"),Map.new(&2,Waits.Receipt)),[])
      +timing_runs = Bool.pick(List<&2,S.Evidence>,t3_gap,runs,Execution.runs_with_possible_execution(runs,execution,cutoff))
      +local = S.concat(~S.Evidence,[timing_runs,A.classifiers(rows,"operation"),triggers,gaps])
      +binding_runs = Bool.pick(List<&2,S.Evidence>,t3_gap,[],Bindings.cutoff_witnesses(timing_runs,observed_runs,cutoff,[]))
      (Trace.PreparedRows{runs,S.concat(~S.Evidence,[local,Waits.attach(ci,gaps)]),incomplete,ci_gap,context,binding_runs},conflicts)

def prepare_local(table: Map<&2,A.Receipt>, partial: Bool,
    t3_partial: Bool, ci_partial: Bool, execution: Execution.History, observed_runs: Map<&2,A.Receipt>,
    cutoff: Nat, legacy: Set) -> Trace.PreparedRows & Nat:
  +receipts = Map.values(&2,A.Receipt,table)
  +indexed = A.selected(receipts,[],0n,False{},False{},False{})
  prepare_trace_rows(indexed,A.witnesses(receipts,[]),partial,t3_partial,ci_partial,execution,observed_runs,cutoff,legacy)

type TraceState is Data:
  TraceState{from: Nat, to: Nat, observed: Nat, receipts: Map<&2,A.Receipt>, codex: V.Input,
    partial: Bool, t3Partial: Bool, ciPartial: Bool, execution: Execution.History, observedRuns: Map<&2,A.Receipt>,
    turns: Map<&2,Native.Turn>}

def empty_codex() -> V.Input:
  V.Input{[],Map.new(&2,Pair.TextClaim),Map.new(&2,Pair.TextClaim),Map.new(&2,Bool),Set.new(),Set.new()}

def trace_start(from: Nat, to: Nat, observed: Nat) -> TraceState:
  TraceState{from,to,observed,Map.new(&2,A.Receipt),empty_codex(),False{},False{},False{},Execution.start(),
    Map.new(&2,A.Receipt),Map.new(&2,Native.Turn)}

def native_pr_claim(source: String, kind: String, +row: W.Value, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match source kind:
    case "codex_history" "codex_pr_link":
      +stamp = Input.clock(row,"timestampMs")
      +seen = Input.clock(row,"observedMs")
      +valid = Bool.and(String.eq(W.field(row,"linkSource"),"created"),Bool.and(Nat.is_gt(stamp,0n),Nat.is_le(stamp,seen)))
      claim : S.Evidence = S.Evidence{"codex_history","codex_pr_link",W.field(row,"eventId"),W.field(row,"threadId"),"",
        W.field(row,"sessionId"),W.field(row,"prNumber"),"",stamp,seen,seen,0n,0n,0n,
        W.field(row,"repository"),"","","","",S.no_tool_evidence()}
      Bool.pick(List<&2,S.Evidence>,valid,claim <> out,out)
    case _ _: out

def native_pr_claims(rows: List<&2,W.InputRow>, out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case W.InputRow{_,+envelope} <> rest:
      +row = W.at(envelope,"record")
      native_pr_claims(rest,native_pr_claim(Input.source(envelope),W.field(row,"kind"),row,out))

def trace_accept(state: TraceState, +records: List<&2,S.Evidence>, +native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> TraceState:
  match state:
    case TraceState{+from,+to,+observed,receipts,codex,prior,prior_t3,prior_ci,execution,observed_runs,turns}:
      local calls = A.index(native_pr_claims(native,records),to,observed,receipts) V.index_rows(native,from,to,codex)
      +history = Execution.history(records,to,execution)
      +before_cutoff = Bindings.observe(records,Nat.min(to,observed),observed_runs)
      TraceState{from,to,observed,local,calls,Bool.or(prior,partial),Bool.or(prior_t3,t3_partial),Bool.or(prior_ci,ci_partial),
        history,before_cutoff,Native.index(native,Nat.min(to,observed),turns)}

def prepare_native(turned: Native.Projection, receipts: Map<&2,A.Receipt>, partial: Bool, t3_partial: Bool,
    ci_partial: Bool, execution: Execution.History, observed_runs: Map<&2,A.Receipt>, +cutoff: Nat, legacy: Set) -> Trace.PreparedRows & Nat:
  match turned:
    case Native.Projection{runs,gap}:
      prepare_local(A.index(runs,cutoff,cutoff,receipts),Bool.or(partial,gap),t3_partial,ci_partial,execution,observed_runs,cutoff,legacy)

def prepare(state: TraceState) -> Trace.PreparedRows & Nat:
  match state:
    case TraceState{_,to,_,+receipts,_,partial,t3_partial,ci_partial,execution,observed_runs,turns}:
      +legacy = legacy_sessions(Map.values(&2,A.Receipt,receipts),Set.new())
      prepare_native(Native.finish_index(turns,legacy),receipts,partial,t3_partial,ci_partial,execution,observed_runs,to,legacy)

def publish_trace(prepared: Trace.PreparedRows & Nat, calls: List<&2,Pair.Call>, from: Nat, to: Nat) -> Trace.Publication & Nat:
  match prepared:
    case (local,conflicts): (Trace.publication(local,calls,from,to,True{}),conflicts)

def finish_prepared(local: Trace.PreparedRows & Nat, state: TraceState) -> Trace.Publication & Nat:
  match state:
    case TraceState{+from,+to,_,_,codex,_,_,_,_,_,_}:
      publish_trace(local,Trace.pair_codex(codex,from,to),from,to)

def finish_trace(+state: TraceState) -> Trace.Publication & Nat:
  finish_prepared(prepare(state),state)

def published_trace(result: Trace.Publication & Nat) -> Trace.Publication:
  match result:
    case (publication,_): publication

def trace_finish(state: TraceState) -> Trace.Publication:
  published_trace(finish_trace(state))

def thread_traces(records: List<&2,S.Evidence>, native: List<&2,W.InputRow>, from: Nat, to: Nat, observed: Nat,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> Trace.Publication:
  trace_finish(trace_accept(trace_start(from,to,observed),records,native,partial,t3_partial,ci_partial))
