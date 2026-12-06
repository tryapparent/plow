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

def observed_prefix(+start: Nat, seen: Nat, +cutoff: Nat) -> Nat:
  +through = Nat.min(seen,cutoff)
  Bool.pick(Nat,Bool.and(Nat.is_gt(start,0n),Nat.is_lt(start,through)),through,0n)

type ExecutionBounds is Data:
  ExecutionBounds{start: Nat, end: Nat, observedThrough: Nat, complete: Bool}

def execution_bounds(+status: String, has_session: Bool, +stamp: Nat, +seen: Nat, +requested: Nat,
    +started: Nat, +ended: Nat, +cutoff: Nat) -> ExecutionBounds:
  +start = Bool.pick(Nat,Nat.is_gt(started,0n),started,Bool.pick(Nat,Nat.is_gt(requested,0n),requested,stamp))
  +reported_end = Nat.min(ended,cutoff)
  +end_known = Bool.and(terminal(status),Nat.is_lt(start,reported_end))
  +until = Bool.pick(Nat,end_known,reported_end,cutoff)
  +clocked = Bool.and(has_session,Nat.is_gt(started,0n))
  +complete = Bool.and(clocked,Bool.and(end_known,Nat.is_ge(cutoff,ended)))
  +running = Bool.and(String.eq(status,"running"),Nat.is_eq(ended,0n))
  +observed = Bool.and(clocked,Bool.and(running,Bool.and(Nat.is_lt(started,seen),Nat.is_le(seen,cutoff))))
  ExecutionBounds{start,until,Bool.pick(Nat,complete,until,Bool.pick(Nat,observed,seen,0n)),complete}

def trigger_kind(kind: String) -> Bool:
  match kind:
    case "t3_human_input": True{}
    case "t3_notification": True{}
    case "t3_scheduled_trigger": True{}
    case "t3_agent_handoff": True{}
    case _: False{}

def trigger_rows(rows: List<&2,S.Evidence>, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case S.Evidence{_,kind,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          trigger_rows(rest,Bool.pick(List<&2,S.Evidence>,trigger_kind(kind),row <> out,out))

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

def append(gap: Gap, source: String, id: String, thread: String, run: String, +req: Nat,
    prior: Nat, valid: Bool, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match gap:
    case Gap{+name,activity}:
      Bool.pick(List<&2,S.Evidence>,Bool.and(valid,W.named(name)),
        S.Evidence{source,"t3_inter_run",id,thread,run,activity,name,"",req,0n,0n,0n,prior,req,"","","","","",S.no_tool_evidence()} <> out,out)

def gap_label(source: String, found: Map<&2,P.TextClaim> & P.TextClaim, partial: Bool, +open: Bool) -> Gap:
  match source open:
    case "codex_history" False{}: Gap{"Between observed turns · trigger unknown",""}
    case _ _: label(found,Bool.or(partial,open))

def collect(rows: List<&2,S.Evidence>, +events: Map<&2,P.TextClaim>, +owner: String, +busy_until: Nat, +open: Bool,
    +partial: Bool, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case S.Evidence{+source,_,id,+thread,+run,_,_,status,_,_,_,+req,start,+end,_,_,_,_,_,_} <> rest:
      +same = String.eq(owner,thread)
      +prior = Bool.pick(Nat,same,busy_until,0n)
      +still_open = Bool.and(same,open)
      +clocked = Bool.and(Nat.is_gt(end,0n),terminal(status))
      +can_place = Bool.and(Nat.is_gt(prior,0n),Nat.is_lt(prior,req))
      +key = trigger_key(thread,run,req)
      +name = gap_label(source,Map.get(P.TextClaim,P.Absent{},events,key),partial,still_open)
      +next = append(name,source,id,thread,run,req,prior,can_place,out)
      +uncertain = Bool.and(Bool.not(clocked),Nat.is_gt(Nat.max(req,start),0n))
      +tail = Bool.pick(Nat,clocked,Nat.max(prior,end),prior)
      collect(rest,events,thread,tail,Bool.or(still_open,uncertain),partial,next)

def intervals(runs: List<&2,S.Evidence>, events: List<&2,S.Evidence>, partial: Bool) -> List<&2,S.Evidence>:
  collect(S.sort(~S.Evidence,~order,runs),triggers(events,Map.new(&2,P.TextClaim)),"",0n,False{},partial,[])
