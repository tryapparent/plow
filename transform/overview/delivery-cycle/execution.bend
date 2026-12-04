import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W

type History is Data:
  History{queued: Map<&2,Nat>, other: Map<&2,Bool>}

def key(event: String, thread: String, run: String) -> String:
  W.key(event,W.key(thread,run))

def remember_queue(found: Map<&2,Nat> & Nat, key: String, +seen: Nat) -> Map<&2,Nat>:
  match found:
    case (table,prior): Map.set(&2,Nat,table,key,Nat.min(prior,seen))

def witness(status: String, start: Nat, +seen: Nat, +id: String, +session: String, history: History) -> History:
  match status start history:
    case "queued" 0n History{queued,other}:
      +owner = W.key(id,session)
      History{remember_queue(Map.get(Nat,seen,queued,owner),owner,seen),other}
    case "cancelled" 0n history: history
    case _ _ History{queued,other}:
      History{queued,Map.set(&2,Bool,other,id,True{})}

def history(rows: List<&2,S.Evidence>, +cutoff: Nat, +out: History) -> History:
  match rows:
    case []: out
    case S.Evidence{_,"run",event,thread,run,session,_,status,stamp,+seen,_,_,start,_,_,_,_,_,_,_} <> rest:
      +admitted = Bool.and(Nat.is_le(stamp,cutoff),Bool.and(Nat.is_gt(seen,0n),Nat.is_le(seen,cutoff)))
      history(rest,cutoff,Bool.pick(History,admitted,witness(status,start,seen,key(event,thread,run),session,out),out))
    case _ <> rest: history(rest,cutoff,out)

def present(found: Map<&2,Bool> & Bool) -> Bool:
  match found:
    case (_,value): value

def queued_before(found: Map<&2,Nat> & Nat, +end: Nat, cutoff: Nat) -> Bool:
  match found:
    case (_,seen): Bool.and(Nat.is_le(seen,end),Nat.is_le(end,cutoff))

def pre_execution(status: String, +end: Nat, +id: String, session: String, cutoff: Nat, facts: History) -> Bool:
  match status facts:
    case "queued" History{_,other}:
      Bool.not(present(Map.get(Bool,False{},other,id)))
    case "cancelled" History{queued,other}:
      +before = queued_before(Map.get(Nat,Nat.add(end,1n),queued,W.key(id,session)),end,cutoff)
      Bool.and(before,Bool.not(present(Map.get(Bool,False{},other,id))))
    case _ _: False{}

def pre_execution_row(row: S.Evidence, facts: History, cutoff: Nat) -> Bool:
  match row:
    case S.Evidence{_,"run",event,thread,run,session,_,status,_,_,_,_,0n,end,_,_,_,_,_,_}:
      pre_execution(status,end,key(event,thread,run),session,cutoff,facts)
    case _: False{}

def eligible(rows: List<&2,S.Evidence>, +facts: History, +cutoff: Nat) -> List<&2,S.Evidence>:
  match rows:
    case []: []
    case +row <> rest:
      +tail = eligible(rest,facts,cutoff)
      Bool.pick(List<&2,S.Evidence>,pre_execution_row(row,facts,cutoff),tail,row <> tail)

def spend_runs(runs: List<&2,S.Evidence>, observations: List<&2,S.Evidence>, +cutoff: Nat) -> List<&2,S.Evidence>:
  eligible(runs,history(observations,cutoff,History{Map.new(&2,Nat),Map.new(&2,Bool)}),cutoff)
