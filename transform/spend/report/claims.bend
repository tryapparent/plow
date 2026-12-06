import Base
import ../../runtime/json.bend as W
import ../../runtime/event.bend as E
import ./usage-retractions.bend as Retractions
import ./action-revisions.bend as Revisions

type Claim is Data:
  Claim{session: String, at: Nat, event: String, kind: String, digest: String, ref: E.Reference, record: W.Value}

type Slot is Data:
  Empty{}
  Observed{claim: Claim}
  Conflict{guards: List<&2,Claim>}

type Index is Data:
  Index{slots: Map<&2,Slot>, unknown: Nat}

def identify(+record: W.Value, +ref: W.Value, clock: Maybe<&2,Nat>, version: Maybe<&2,Nat>) -> Slot:
  match clock version:
    case Some{1n+at} Some{1n}:
      +session = W.field(record,"sessionId")
      +event = W.field(record,"eventId")
      +digest = W.field(ref,"lineSha256")
      +timestamp = W.field(ref,"timestampNs")
      +valid = Bool.and(W.named(session),Bool.and(W.named(event),Bool.and(W.named(digest),W.named(timestamp))))
      locator : E.Reference = E.Reference{1n,"codex_history",W.field(W.at(ref,"labels"),"plow_hour"),timestamp,digest}
      Bool.pick(Slot,valid,Observed{Claim{session,Nat.add(at,1n),event,W.field(record,"kind"),digest,locator,record}},Empty{})
    case _ _: Empty{}

def locator_key(ref: E.Reference) -> String:
  match ref:
    case E.Reference{_,_,hour,timestamp,digest}: W.key(W.key(digest,timestamp),hour)

def choose_reference(+current: Claim, +previous: Claim) -> Slot:
  match current previous:
    case Claim{s,t,e,k,d,+ref,r} Claim{p,u,f,l,h,+prior,q}:
      Bool.pick(Slot,String.is_lt(locator_key(ref),locator_key(prior)),
        Observed{Claim{s,t,e,k,d,ref,r}},Observed{Claim{p,u,f,l,h,prior,q}})

def different_turn(+prior: String, +next: String) -> Bool:
  Bool.and(Bool.and(W.named(prior),W.named(next)),Bool.not(String.eq(prior,next)))

def prefer_operations(one: String, two: String, current: Claim, previous: Claim) -> Slot:
  match one two:
    case "" "": choose_reference(current,previous)
    case "" _: Observed{previous}
    case _ "": Observed{current}
    case _ _: Bool.pick(Slot,String.eq(one,two),choose_reference(current,previous),Conflict{[]})

def richer_action(+current: Claim, +previous: Claim) -> Slot:
  match current previous:
    case Claim{s,t,e,k,d,ref,+record} Claim{p,u,f,l,h,prior,+old}:
      prefer_operations(W.field(record,"nestedOperations"),W.field(old,"nestedOperations"),
        Claim{s,t,e,k,d,ref,record},Claim{p,u,f,l,h,prior,old})

def action_reference(current: Claim, previous: Claim, turn: String, prior_turn: String) -> Slot:
  match turn prior_turn:
    case "" "": richer_action(current,previous)
    case "" _: Observed{previous}
    case _ "": Observed{current}
    case _ _: richer_action(current,previous)

def action_input(tool: String, record: W.Value) -> String:
  match tool:
    case "": ""
    case _: W.field(record,"toolInput")

def action_preview(same_tool: Bool, same_input: Bool, input: String, prior_input: String, turn: String, prior_turn: String,
    current: Claim, previous: Claim) -> Slot:
  match same_tool same_input input prior_input:
    case True{} True{} _ _: action_reference(current,previous,turn,prior_turn)
    case True{} False{} "" _: Observed{previous}
    case True{} False{} _ "": Observed{current}
    case _ _ _ _: Conflict{[]}

def action_projection(+tool: String, +input: String, +prior_tool: String, +prior_input: String, turn: String, prior_turn: String,
    current: Claim, previous: Claim) -> Slot:
  match tool prior_tool:
    case "" "": action_reference(current,previous,turn,prior_turn)
    case "" _: Observed{previous}
    case _ "": Observed{current}
    case tool prior_tool:
      action_preview(String.eq(tool,prior_tool),String.eq(input,prior_input),input,prior_input,turn,prior_turn,current,previous)

def compatible_action(compatible: Bool, +record: W.Value, +prior_record: W.Value,
    turn: String, prior_turn: String, current: Claim, previous: Claim) -> Slot:
  match compatible:
    case False{}: Conflict{[]}
    case True{}:
      +tool = W.field(record,"toolName")
      +prior_tool = W.field(prior_record,"toolName")
      action_projection(tool,action_input(tool,record),prior_tool,action_input(prior_tool,prior_record),turn,prior_turn,current,previous)

def action_revision(same_clock: Bool, +record: W.Value, +prior_record: W.Value, current: Claim, previous: Claim) -> Slot:
  +turn = W.field(record,"turnId")
  +prior_turn = W.field(prior_record,"turnId")
  +same_call = Bool.not(different_turn(W.field(record,"callId"),W.field(prior_record,"callId")))
  compatible_action(Bool.and(same_clock,Bool.and(same_call,Bool.not(different_turn(turn,prior_turn)))),
    record,prior_record,turn,prior_turn,current,previous)

def action_guard(claim: Claim, guards: List<&2,Claim>) -> List<&2,Claim>:
  match claim:
    case Claim{session,at,event,"function_call",digest,ref,_}:
      Claim{session,at,event,"action_conflict",digest,ref,W.NullValue{}} <> guards
    case _: guards

def guard_revision(slot: Slot, current: Claim, previous: Claim) -> Slot:
  match slot:
    case Conflict{_}: Conflict{action_guard(current,action_guard(previous,[]))}
    case _: slot

def deduplicate(prior: Slot, claim: Claim) -> Slot:
  match prior claim:
    case Observed{Claim{p,+u,f,l,h,prior,+q}} Claim{s,+t,e,"function_call",d,ref,+r}:
      +current : Claim = Claim{s,t,e,"function_call",d,ref,r}
      +previous : Claim = Claim{p,u,f,l,h,prior,q}
      guard_revision(action_revision(Nat.is_eq(t,u),r,q,current,previous),current,previous)
    case Observed{Claim{p,u,+f,l,+h,prior,q}} Claim{s,t,+e,k,+d,ref,r}:
      Bool.pick(Slot,Bool.and(String.eq(e,f),String.eq(d,h)),
        choose_reference(Claim{s,t,e,k,d,ref,r},Claim{p,u,f,l,h,prior,q}),Conflict{[]})
    case Empty{} claim: Observed{claim}
    case Conflict{guards} claim: Conflict{action_guard(claim,guards)}

def add(found: Map<&2,Slot> & Slot, key: String, +claim: Claim, unknown: Nat) -> Index:
  match found:
    case (slots,prior): Index{Map.set(&2,Slot,slots,key,deduplicate(prior,claim)),unknown}

def identity(kind: String, at: Nat, event: String) -> String:
  match kind:
    case "token_count": W.key("usage",Nat.show(at))
    case "token_count_compaction": W.key("compaction",event)
    case "assistant_response": W.key("response",event)
    case _: W.key("action",event)

def ingest(decoded: Slot, indexed: Index) -> Index:
  match decoded indexed:
    case Observed{Claim{+session,+at,+event,+kind,digest,ref,record}} Index{slots,unknown}:
      +key = W.key(session,identity(kind,at,event))
      add(Map.get(Slot,Empty{},slots,key),key,Claim{session,at,event,kind,digest,ref,record},unknown)
    case _ Index{slots,unknown}: Index{slots,Nat.add(unknown,1n)}

def retain(found: Map<&2,Bool> & Bool, claim: Slot, indexed: Index) -> Index:
  match found:
    case (_,True{}): indexed
    case (_,False{}): ingest(claim,indexed)

def usage(decoded: Slot, retracted: Map<&2,Bool>, indexed: Index) -> Index:
  match decoded:
    case +claim:
      match claim:
        case Observed{Claim{session,at,_,_,digest,_,_}}:
          retain(Map.get(Bool,False{},retracted,Retractions.key(session,at,digest)),claim,indexed)
        case _: ingest(claim,indexed)

def accepts(source: String, kind: String, +row: W.Value, +ref: W.Value, retracted: Map<&2,Bool>,
    revisions: Map<&2,Nat>, +indexed: Index) -> Index:
  match source kind:
    case "codex_history" "token_count": usage(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),retracted,indexed)
    case "codex_history" "token_count_compaction": ingest(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),indexed)
    case "codex_history" "function_call":
      Bool.pick(Index,Revisions.superseded(revisions,row,ref),indexed,
        ingest(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),indexed))
    case "codex_history" "assistant_response": ingest(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),indexed)
    case _ _: indexed

def index_rows(rows: List<&2,W.InputRow>, +retracted: Map<&2,Bool>, +revisions: Map<&2,Nat>, indexed: Index) -> Index:
  match rows:
    case []: indexed
    case W.InputRow{_,+envelope} <> rest:
      +ref = W.at(envelope,"reference")
      +record = W.at(envelope,"record")
      index_rows(rest,retracted,revisions,accepts(W.field(W.at(ref,"labels"),"plow_source"),
        W.field(record,"kind"),record,ref,retracted,revisions,indexed))

def index(+rows: List<&2,W.InputRow>, indexed: Index) -> Index:
  index_rows(rows,Retractions.index(rows,Map.new(&2,Bool)),Revisions.index(rows,Map.new(&2,Nat)),indexed)

def collect(slots: List<&2,Slot>, +claims: List<&2,Claim>, +unknown: Nat) -> List<&2,Claim> & Nat:
  match slots:
    case []: (claims,unknown)
    case Observed{claim} <> rest: collect(rest,claim <> claims,unknown)
    case Conflict{guards} <> rest: collect(rest,List.append(&2,Claim,guards,claims),Nat.add(unknown,1n))
    case Empty{} <> rest: collect(rest,claims,Nat.add(unknown,1n))

def claim_before(a: Claim, b: Claim) -> Bool:
  match a b:
    case Claim{+s,+t,+e,+k,_,_,_} Claim{+u,+v,+f,+l,_,_,_}:
      +same_time = Bool.pick(Bool,String.eq(k,l),String.is_lt(e,f),String.is_lt(k,l))
      Bool.pick(Bool,String.eq(s,u),Bool.pick(Bool,Nat.is_eq(t,v),same_time,Nat.is_lt(t,v)),String.is_lt(s,u))
