import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../../thread-lifecycle.bend as Life

type Binding is Data:
  Binding{threadKey: String, runKey: String, sessionId: String, startMs: Nat, endMs: Nat, observedThroughMs: Nat, complete: Bool}

def run_key(run: String) -> String:
  String.append("run:",run)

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
