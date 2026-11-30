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

def trigger_kind(kind: String) -> Bool:
  match kind:
    case "t3_human_input": True{}
    case "t3_notification": True{}
    case "t3_scheduled_trigger": True{}
    case "t3_agent_handoff": True{}
    case _: False{}

def trigger_receipt(thread: String, run: String, at: Nat, id: String) -> String:
  W.key(thread,W.key(run,W.key(Nat.show(at),id)))

def scheduled_receipts(rows: List<&2,S.Evidence>, +out: Set) -> Set:
  match rows:
    case []: out
    case S.Evidence{_,"t3_scheduled_trigger",id,thread,run,_,_,_,at,_,_,_,_,_,_,_,_,_,_,_} <> rest:
      scheduled_receipts(rest,Set.add(out,trigger_receipt(thread,run,at,id)))
    case _ <> rest: scheduled_receipts(rest,out)

def omit_shadowed(found: Set & Bool, +row: S.Evidence, +out: List<&2,S.Evidence>) -> Set & List<&2,S.Evidence>:
  match found:
    case (scheduled,shadowed):
      (scheduled,Bool.pick(List<&2,S.Evidence>,shadowed,out,row <> out))

def trigger_row(+row: S.Evidence, +scheduled: Set, +out: List<&2,S.Evidence>) -> Set & List<&2,S.Evidence>:
  match row:
    case S.Evidence{_,"t3_human_input",id,thread,run,_,_,_,at,_,_,_,_,_,_,_,_,_,_,_}:
      omit_shadowed(Set.has(scheduled,trigger_receipt(thread,run,at,id)),row,out)
    case S.Evidence{_,kind,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
      (scheduled,Bool.pick(List<&2,S.Evidence>,trigger_kind(kind),row <> out,out))

def trigger_rows(rows: List<&2,S.Evidence>, state: Set & List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows state:
    case [] Tuple{_,out}: out
    case row <> rest Tuple{scheduled,out}:
      trigger_rows(rest,trigger_row(row,scheduled,out))

def observed_triggers(+rows: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  trigger_rows(rows,(scheduled_receipts(rows,Set.new()),[]))

def order(a: S.Evidence, b: S.Evidence) -> Bool:
  match a b:
    case S.Evidence{_,_,id_a,+thread_a,_,_,_,_,_,_,_,+req_a,_,_,_,_,_,_,_,_}
         S.Evidence{_,_,id_b,+thread_b,_,_,_,_,_,_,_,+req_b,_,_,_,_,_,_,_,_}:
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
    case S.Evidence{_,kind,_,thread,run,_,_,_,at,_,_,_,_,_,_,_,_,_,_,_} <> rest:
      +key = trigger_key(thread,run,at)
      triggers(rest,put(Map.get(P.TextClaim,P.Absent{},table,key),key,kind))

type Gap is Data:
  Gap{name: String, activity: String}

def label(found: Map<&2,P.TextClaim> & P.TextClaim, partial: Bool) -> Gap:
  match found partial:
    case Tuple{_, P.AssertedText{"t3_human_input"}} False{}: Gap{"Idle until human input","human_wait"}
    case Tuple{_, P.AssertedText{"t3_notification"}} False{}: Gap{"Idle until T3 notification","notification_wait"}
    case Tuple{_, P.AssertedText{"t3_human_input"}} True{}: Gap{"Observed run end to human input","human_wait"}
    case Tuple{_, P.AssertedText{"t3_notification"}} True{}: Gap{"Observed run end to T3 notification","notification_wait"}
    case Tuple{_, P.AssertedText{"t3_scheduled_trigger"}} False{}: Gap{"Between scheduled runs","scheduled_wait"}
    case Tuple{_, P.AssertedText{"t3_agent_handoff"}} False{}: Gap{"Waiting for agent handoff","agent_handoff_wait"}
    case Tuple{_, P.AssertedText{"t3_scheduled_trigger"}} True{}: Gap{"Observed run end to scheduled request","scheduled_wait"}
    case Tuple{_, P.AssertedText{"t3_agent_handoff"}} True{}: Gap{"Observed run end to agent handoff","agent_handoff_wait"}
    case _ False{}: Gap{"Between runs · trigger unknown",""}
    case _ True{}: Gap{"",""}

def append(gap: Gap, source: String, id: String, thread: String, +req: Nat,
    prior: Nat, valid: Bool, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match gap:
    case Gap{+name,activity}:
      Bool.pick(List<&2,S.Evidence>,Bool.and(valid,W.named(name)),
        S.Evidence{source,"t3_inter_run",id,thread,"",activity,name,"",req,0n,0n,0n,prior,req,"","","","","",S.no_tool_evidence()} <> out,out)

def collect(rows: List<&2,S.Evidence>, +events: Map<&2,P.TextClaim>, +owner: String, +busy_until: Nat, +open: Bool,
    +partial: Bool, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case S.Evidence{source,_,id,+thread,run,_,_,status,_,_,_,+req,start,+end,_,_,_,_,_,_} <> rest:
      +same = String.eq(owner,thread)
      +prior = Bool.pick(Nat,same,busy_until,0n)
      +still_open = Bool.and(same,open)
      +clocked = Bool.and(Nat.is_gt(end,0n),terminal(status))
      +can_place = Bool.and(Nat.is_gt(prior,0n),Nat.is_lt(prior,req))
      +key = trigger_key(thread,run,req)
      +name = label(Map.get(P.TextClaim,P.Absent{},events,key),Bool.or(partial,still_open))
      +next = append(name,source,id,thread,req,prior,can_place,out)
      +uncertain = Bool.and(Bool.not(clocked),Nat.is_gt(Nat.max(req,start),0n))
      +tail = Bool.pick(Nat,clocked,Nat.max(prior,end),prior)
      collect(rest,events,thread,tail,Bool.or(still_open,uncertain),partial,next)

def intervals(runs: List<&2,S.Evidence>, events: List<&2,S.Evidence>, partial: Bool) -> List<&2,S.Evidence>:
  collect(S.sort(~S.Evidence,~order,runs),triggers(events,Map.new(&2,P.TextClaim)),"",0n,False{},partial,[])
