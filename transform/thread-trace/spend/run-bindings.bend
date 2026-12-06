import Base
import ../../activity.bend as A
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../../thread-lifecycle.bend as Life

type Binding is Data:
  Binding{threadKey: String, runKey: String, sessionId: String, startMs: Nat, endMs: Nat, observedThroughMs: Nat, complete: Bool}

def run_key(run: String) -> String:
  String.append("run:",run)

def observe(rows: List<&2,S.Evidence>, +cutoff: Nat, index: Map<&2,A.Receipt>) -> Map<&2,A.Receipt>:
  A.index(A.classifiers(rows,"run"),cutoff,cutoff,index)

def matching_prefix(current: S.Evidence, prior: S.Evidence) -> Bool:
  match current prior:
    case S.Evidence{"t3_history","run",_,thread,run,session,_,"running",_,_,_,requested,start,0n,_,_,_,_,_,_}
         S.Evidence{"t3_history","run",_,old_thread,old_run,old_session,_,"running",_,_,_,old_requested,old_start,0n,_,_,_,_,_,_}:
      Bool.and(String.eq(thread,old_thread),Bool.and(String.eq(run,old_run),Bool.and(String.eq(session,old_session),
        Bool.and(Nat.is_eq(requested,old_requested),Nat.is_eq(start,old_start)))))
    case _ _: False{}

def eligible_witness(found: Map<&2,A.Receipt> & A.Receipt, +current: S.Evidence) -> S.Evidence:
  match found:
    case (_,A.Current{+prior,_,_}): Bool.pick(S.Evidence,matching_prefix(current,prior),prior,current)
    case _: current

def select_witness(late: Bool, index: Map<&2,A.Receipt>, +current: S.Evidence) -> S.Evidence:
  match late:
    case True{}: eligible_witness(Map.get(A.Receipt,A.Missing{},index,A.entity(current)),current)
    case False{}: current

def cutoff_witnesses(rows: List<&2,S.Evidence>, +index: Map<&2,A.Receipt>, +cutoff: Nat,
    +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: List.reverse(&2,S.Evidence,out)
    case +row <> rest:
      match row:
        case S.Evidence{"t3_history","run",_,_,_,_,_,"running",_,seen,_,_,_,0n,_,_,_,_,_,_}:
          +selected = select_witness(Nat.is_gt(seen,cutoff),index,row)
          cutoff_witnesses(rest,index,cutoff,selected <> out)
        case _: cutoff_witnesses(rest,index,cutoff,row <> out)

def append(+thread: String, +run: String, +session: String, bounds: Life.ExecutionBounds,
    +from: Nat, +tail: List<&2,Binding>) -> List<&2,Binding>:
  match bounds:
    case Life.ExecutionBounds{+start,+end,through,complete}:
      +named = Bool.and(W.named(thread),Bool.and(W.named(run),W.named(session)))
      +visible = Bool.and(Nat.is_lt(start,end),Nat.is_lt(from,end))
      Bool.pick(List<&2,Binding>,Bool.and(named,visible),
        Binding{thread,run_key(run),session,start,end,through,complete} <> tail,tail)

def collect(rows: List<&2,S.Evidence>, +from: Nat, +cutoff: Nat, +bindings: List<&2,Binding>) -> List<&2,Binding>:
  match rows:
    case []: List.reverse(&2,Binding,bindings)
    case S.Evidence{"t3_history","run",_,thread,run,+session,_,status,stamp,seen,_,req,started,end,_,_,_,_,_,_} <> rest:
      +next = append(thread,run,session,Life.execution_bounds(status,W.named(session),stamp,seen,req,started,end,cutoff),
        from,bindings)
      collect(rest,from,cutoff,next)
    case _ <> rest: collect(rest,from,cutoff,bindings)

def covered(partial: Bool, rows: List<&2,S.Evidence>, from: Nat, cutoff: Nat) -> List<&2,Binding>:
  match partial:
    case True{}: []
    case False{}: collect(rows,from,cutoff,[])
