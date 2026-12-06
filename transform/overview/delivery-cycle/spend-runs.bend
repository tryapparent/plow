import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../../runtime/event.bend as E
import ../../thread-lifecycle.bend as Life

type Run is Data:
  Run{key: String, thread: String, session: String, start: Nat, end: Nat, observedThrough: Nat, complete: Bool}

def bounded_run(+thread: String, +id: String, session: String, bounds: Life.ExecutionBounds) -> Maybe<&2,Run>:
  match bounds:
    case Life.ExecutionBounds{+start,+until,through,complete}:
      Bool.pick(Maybe<&2,Run>,Bool.and(W.named(thread),Bool.and(W.named(id),Nat.is_lt(start,until))),
        Some{Run{W.key(thread,id),thread,session,start,until,through,complete}},None{})

def read_run(row: S.Evidence, cutoff: Nat) -> Maybe<&2,Run>:
  match row:
    case S.Evidence{_,"run",_,thread,id,+session,_,status,stamp,seen,_,req,started,end,_,_,_,_,_,_}:
      bounded_run(thread,id,session,Life.execution_bounds(status,W.named(session),stamp,seen,req,started,end,cutoff))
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

def at_time(rows: List<&2,Run>, +at: Nat) -> List<&2,Run>:
  match rows:
    case []: []
    case +run <> rest:
      match run:
        case Run{_,_,_,start,end,_,_}:
          +tail = at_time(rest,at)
          Bool.pick(List<&2,Run>,Bool.and(Nat.is_ge(at,start),Nat.is_lt(at,end)),run <> tail,tail)

def overlapping(runs: List<&2,Run>, +first: Nat, +last: Nat) -> List<&2,Run>:
  match runs:
    case []: []
    case Run{key,thread,session,+start,+end,through,complete} <> rest:
      +tail = overlapping(rest,first,last)
      Bool.pick(List<&2,Run>,Bool.and(Nat.is_le(start,last),Nat.is_lt(first,end)),
        Run{key,thread,session,start,end,through,complete} <> tail,tail)

def contained(runs: List<&2,Run>, +at: Nat, +receipt_at: Nat) -> Nat:
  match runs:
    case [Run{_,_,_,start,_,through,_}]:
      Bool.pick(Nat,Bool.and(Nat.is_le(start,at),Nat.is_lt(receipt_at,through)),at,receipt_at)
    case _: receipt_at

def before_receipt(witnessed: Maybe<&2,Nat>, runs: List<&2,Run>, +receipt_at: Nat) -> Nat:
  match witnessed:
    case Some{+at}: contained(overlapping(runs,at,receipt_at),at,receipt_at)
    case None{}: receipt_at

# Keep the legacy receipt clock unless both observations identify the same
# unique T3 execution within its observed bound.
def charge_clock(witness: Maybe<&2,E.Reference>, runs: List<&2,Run>, receipt_at: Nat) -> Nat:
  match witness:
    case Some{ref}: before_receipt(E.observed(ref),runs,receipt_at)
    case None{}: receipt_at
