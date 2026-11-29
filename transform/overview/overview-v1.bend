import Base
import ../activity.bend as A
import ../activity-spans.bend as S
import ../activity-ci.bend as CI
import ../runtime/json.bend as W
import ./activity-input.bend as I
import ./runtime.bend as R
import ./lifecycle.bend as L

type Coverage is Data:
  Coverage{partial: Bool, unknownRunClocks: Nat, conflictingActivityRecords: Nat,
    freshThreadObservations: Nat, staleThreadObservations: Nat, conflictingThreadObservations: Nat,
    lifecycleStatus: String, lifecycleFreshnessMs: Nat}

type Report is Data:
  Rejected{}
  Report{version: Nat, windowStartMs: Nat, cutoffMs: Nat, coverage: Coverage, workShare: R.WorkShare,
    operations: List<&2,R.Operation>, activeThreads: List<&2,L.ActiveThread>}

def combine(+activity: A.Indexed, lifecycle: L.Lifecycle, +from: Nat, +cutoff: Nat, +partial: Bool) -> Report:
  match activity lifecycle:
    case A.Indexed{+rows,+activity_conflicts,_,_,_} L.Lifecycle{threads,fresh,stale,+observation_conflicts,observed,poll_partial}:
      +batches = Map.values(&2,A.Batch,A.batches(rows,Map.new(&2,A.Batch)))
      +count = List.length(&2,A.Batch,batches)
      +depth = Bool.pick(Nat,Nat.is_lt(count,64n),0n,3n)
      +timing = S.sort(~S.Thread,~A.thread_before,A.prepare_parallel(depth,batches,count,from,cutoff))
      +ci = CI.overview_jobs(A.classifiers(rows,"github_actions_job"),from,cutoff)
      +ops = R.operations(S.concat(~S.Thread,[timing,ci]))
      +unknown = A.clock_gaps(A.classifiers(rows,"run"),from,cutoff)
      +conflict = Nat.is_gt(Nat.add(activity_conflicts,observation_conflicts),0n)
      +liveness = Bool.pick(String,observed,"observed","unknown")
      Report{3n,from,cutoff,Coverage{Bool.or(Bool.or(partial,poll_partial),conflict),unknown,activity_conflicts,
        fresh,stale,observation_conflicts,liveness,60000n},R.work_share(timing,ops),ops,threads}

def window(+cutoff: Nat, partial: Bool, +rows: List<&2,W.InputRow>, valid: Bool) -> Report:
  match valid:
    case False{}: Rejected{}
    case True{}:
      +from = Nat.sub(cutoff,86400000n)
      +activity = A.selected(Map.values(&2,A.Receipt,
        A.index(I.rows(rows,cutoff,[]),cutoff,cutoff,Map.new(&2,A.Receipt))),[],0n,False{},False{},False{})
      combine(activity,L.active(rows,from,cutoff),from,cutoff,partial)

def checked(cutoff: Maybe<&2,Nat>, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  match cutoff:
    case None{}: Rejected{}
    case Some{+at}: window(at,partial,rows,Nat.is_ge(at,86400000n))

def overview_v1(cutoff: String, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  checked(Nat.read(cutoff),partial,rows)
