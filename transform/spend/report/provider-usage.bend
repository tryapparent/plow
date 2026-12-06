import Base
import ../../runtime/json.bend as W
import ../../runtime/event.bend as E
import ./claims.bend as C
import ../reconcile.bend as R
import ../pricing.bend as P

def charge_key(session: String, clock: Nat, digest: String) -> String:
  W.key("charge",W.key(session,W.key(Nat.show(clock),digest)))

def event_key(session: String, event: String) -> String:
  W.key("event",W.key(session,event))

def remember(found: Map<&2,C.Slot> & C.Slot, key: String, claim: C.Claim) -> Map<&2,C.Slot>:
  match found:
    case (table,prior): Map.set(&2,C.Slot,table,key,C.deduplicate(prior,claim))

def insert(+table: Map<&2,C.Slot>, +key: String, claim: C.Claim) -> Map<&2,C.Slot>:
  remember(Map.get(C.Slot,C.Empty{},table,key),key,claim)

def same_clock(parsed: Maybe<&2,Nat>, at: Nat) -> Bool:
  match parsed:
    case Some{clock}: Nat.is_eq(clock,at)
    case None{}: False{}

def add(+claim: C.Slot, +table: Map<&2,C.Slot>, clock: Maybe<&2,Nat>, +digest: String) -> Map<&2,C.Slot>:
  match claim clock:
    case C.Observed{C.Claim{+session,+at,+event,kind,line,+ref,record}} Some{+charge}:
      +valid = Bool.and(String.starts_with(event,"codex-provider:"),
        Bool.and(Nat.is_eq(String.length(digest),64n),
          Bool.and(Nat.is_le(at,charge),same_clock(E.observed(ref),at))))
      +witness : C.Claim = C.Claim{session,at,event,kind,line,ref,record}
      Bool.pick(Map<&2,C.Slot>,valid,
        insert(insert(table,event_key(session,event),witness),charge_key(session,charge,digest),witness),table)
    case _ _: table

def include(source: String, kind: String, +row: W.Value, +ref: W.Value, table: Map<&2,C.Slot>) -> Map<&2,C.Slot>:
  match source kind:
    case "codex_history" "token_count_provider":
      add(C.identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),table,W.clock(row,"chargeMs"),W.field(row,"chargeSha256"))
    case _ _: table

def index(rows: List<&2,W.InputRow>, table: Map<&2,C.Slot>) -> Map<&2,C.Slot>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      +ref = W.at(envelope,"reference")
      +row = W.at(envelope,"record")
      index(rest,include(W.field(W.at(ref,"labels"),"plow_source"),W.field(row,"kind"),row,ref,table))

def unique(found: Map<&2,C.Slot> & C.Slot, +ref: E.Reference, digest: String) -> Maybe<&2,E.Reference>:
  match found:
    case (_,C.Observed{C.Claim{_,_,_,_,same,_,_}}):
      Bool.pick(Maybe<&2,E.Reference>,String.eq(digest,same),Some{ref},None{})
    case _: None{}

def confirm(found: Map<&2,C.Slot> & C.Slot) -> Maybe<&2,E.Reference>:
  match found:
    case (table,C.Observed{C.Claim{session,_,event,_,digest,ref,_}}):
      unique(Map.get(C.Slot,C.Empty{},table,event_key(session,event)),ref,digest)
    case _: None{}

def find(table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference) -> Maybe<&2,E.Reference>:
  match ref:
    case E.Reference{_,_,_,_,digest}: confirm(Map.get(C.Slot,C.Empty{},table,charge_key(session,at,digest)))


def priced_clock(decision: R.Decision, table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference) -> Maybe<&2,E.Reference>:
  match decision:
    case R.Count{P.Estimated{amount},False{}}:
      Bool.pick(Maybe<&2,E.Reference>,Nat.is_gt(amount,0n),find(table,session,at,ref),None{})
    case _: None{}
