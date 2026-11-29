import Base
import ./activity-spans.bend as S
import ./runtime/json.bend as W
import ./runtime/pair.bend as P

def terminal(status: String) -> Bool:
  match status:
    case "completed": True{}
    case "interrupted": True{}
    case "failed": True{}
    case "cancelled": True{}
    case "rolled_back": True{}
    case _: False{}

def order(a: S.Evidence, b: S.Evidence) -> Bool:
  match a b:
    case S.Evidence{_,_,id_a,+thread_a,_,_,_,_,_,_,_,+req_a,_,_,_,_,_,_}
         S.Evidence{_,_,id_b,+thread_b,_,_,_,_,_,_,_,+req_b,_,_,_,_,_,_}:
      Bool.pick(Bool,String.eq(thread_a,thread_b),
        Bool.pick(Bool,Nat.is_eq(req_a,req_b),String.is_lt(id_a,id_b),Nat.is_lt(req_a,req_b)),
        String.is_lt(thread_a,thread_b))

def trigger_key(owner: String, run: String, at: Nat) -> String:
  W.key(owner,W.key(run,Nat.show(at)))

def put(found: Map<&2,P.TextClaim> & P.TextClaim, +key: String, kind: String) -> Map<&2,P.TextClaim>:
  match found:
    case (table, prior): Map.set(&2,P.TextClaim,table,key,P.text_claim(prior,kind))

def triggers(rows: List<&2,S.Evidence>, +table: Map<&2,P.TextClaim>) -> Map<&2,P.TextClaim>:
  match rows:
    case []: table
    case S.Evidence{_,kind,_,thread,run,_,_,_,at,_,_,_,_,_,_,_,_,_} <> rest:
      +key = trigger_key(thread,run,at)
      triggers(rest,put(Map.get(P.TextClaim,P.Absent{},table,key),key,kind))

def label(found: Map<&2,P.TextClaim> & P.TextClaim) -> String:
  match found:
    case (_, P.AssertedText{"t3_human_input"}): "Idle until human input"
    case (_, P.AssertedText{"t3_notification"}): "Idle until T3 notification"
    case _: "Between runs · trigger unknown"

def append(found: Map<&2,P.TextClaim> & P.TextClaim, source: String, id: String, thread: String, +req: Nat,
    prior: Nat, valid: Bool, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match valid:
    case True{}: S.Evidence{source,"t3_inter_run",id,thread,"","",label(found),"",req,0n,0n,0n,prior,req,"","","",""} <> out
    case False{}: out

def collect(rows: List<&2,S.Evidence>, +events: Map<&2,P.TextClaim>, +owner: String, +busy_until: Nat, +open: Bool,
    +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case S.Evidence{source,_,id,+thread,run,_,_,status,_,_,_,+req,start,+end,_,_,_,_} <> rest:
      +same = String.eq(owner,thread)
      +prior = Bool.pick(Nat,same,busy_until,0n)
      +still_open = Bool.and(same,open)
      +clocked = Bool.and(Nat.is_gt(end,0n),terminal(status))
      +can_place = Bool.and(Bool.not(still_open),Bool.and(Nat.is_gt(prior,0n),Nat.is_lt(prior,req)))
      +key = trigger_key(thread,run,req)
      +next = append(Map.get(P.TextClaim,P.Absent{},events,key),source,id,thread,req,prior,can_place,out)
      +uncertain = Bool.and(Bool.not(clocked),Nat.is_gt(Nat.max(req,start),0n))
      +tail = Bool.pick(Nat,clocked,Nat.max(prior,end),prior)
      collect(rest,events,thread,tail,Bool.or(still_open,uncertain),next)

def intervals(runs: List<&2,S.Evidence>, events: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  collect(S.sort(~S.Evidence,~order,runs),triggers(events,Map.new(&2,P.TextClaim)),"",0n,False{},[])
