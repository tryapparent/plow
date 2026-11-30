import Base
import ../activity.bend as A
import ../activity-ci.bend as CI
import ../activity-spans.bend as S
import ../thread-trace.bend as Trace
import ../thread-lifecycle.bend as Life
import ../runtime/json.bend as W
import ../runtime/transform-v1.bend as V
import ./ci-waits.bend as Waits

def prepare_trace_rows(indexed: A.Indexed, disputed_attempts: List<&2,S.Evidence>,
    partial: Bool, t3_partial: Bool, +ci_partial: Bool) -> Trace.PreparedRows:
  match indexed:
    case A.Indexed{+rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed}:
      +incomplete = Bool.or(partial,Nat.is_gt(conflicts,0n))
      +ci_gap = Bool.or(ci_partial,ci_disputed)
      +ownership_gap = Bool.or(ci_partial,ownership_disputed)
      +t3_gap = Bool.or(t3_partial,lifecycle_disputed)
      +attempts = A.classifiers(rows,"github_actions_attempt")
      +links = S.concat(~S.Evidence,[A.classifiers(rows,"t3_ci_link"),A.classifiers(rows,"t3_pr_link")])
      +ci_rows = S.concat(~S.Evidence,[attempts,A.classifiers(rows,"github_actions_job"),A.classifiers(rows,"github_actions_step")])
      +A.witnesses = S.concat(~S.Evidence,[attempts,disputed_attempts])
      +ci = Bool.pick(List<&2,S.Evidence>,ownership_gap,[],CI.join(ci_rows,links,A.witnesses))
      +runs = A.classifiers(rows,"run")
      +triggers = Life.trigger_rows(rows,[])
      +gaps = Waits.gaps(Life.intervals(runs,triggers,t3_gap),
        Waits.index(A.classifiers(rows,"t3_pr_watch_result"),Map.new(&2,Waits.Receipt)),[])
      +local = S.concat(~S.Evidence,[runs,A.classifiers(rows,"operation"),triggers,gaps])
      Trace.PreparedRows{runs,S.concat(~S.Evidence,[local,Waits.attach(ci,gaps)]),incomplete,ci_gap}

def prepare_local(table: Map<&2,A.Receipt>, partial: Bool,
    t3_partial: Bool, ci_partial: Bool) -> Trace.PreparedRows:
  +receipts = Map.values(&2,A.Receipt,table)
  +indexed = A.selected(receipts,[],0n,False{},False{},False{})
  prepare_trace_rows(indexed,A.witnesses(receipts,[]),partial,t3_partial,ci_partial)

type TraceState is Data:
  TraceState{from: Nat, to: Nat, observed: Nat, receipts: Map<&2,A.Receipt>, codex: V.Input,
    partial: Bool, t3Partial: Bool, ciPartial: Bool}

def trace_start(from: Nat, to: Nat, observed: Nat) -> TraceState:
  TraceState{from,to,observed,Map.new(&2,A.Receipt),Trace.empty_codex(),False{},False{},False{}}

def trace_accept(state: TraceState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> TraceState:
  match state:
    case TraceState{+from,+to,+observed,receipts,codex,prior,prior_t3,prior_ci}:
      local calls = A.index(records,to,observed,receipts) V.index_rows(native,from,to,codex)
      TraceState{from,to,observed,local,calls,Bool.or(prior,partial),Bool.or(prior_t3,t3_partial),Bool.or(prior_ci,ci_partial)}

def trace_finish(state: TraceState) -> Trace.Publication:
  match state:
    case TraceState{+from,+to,_,receipts,codex,partial,t3_partial,ci_partial}:
      local calls = prepare_local(receipts,partial,t3_partial,ci_partial) Trace.pair_codex(codex,from,to)
      Trace.publication(local,calls,from,to)

def thread_traces(records: List<&2,S.Evidence>, native: List<&2,W.InputRow>, from: Nat, to: Nat, observed: Nat,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> Trace.Publication:
  trace_finish(trace_accept(trace_start(from,to,observed),records,native,partial,t3_partial,ci_partial))
