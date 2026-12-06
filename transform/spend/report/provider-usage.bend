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

def unique(found: Map<&2,C.Slot> & C.Slot, claim: C.Claim, digest: String) -> Maybe<&2,C.Claim>:
  match found:
    case (_,C.Observed{C.Claim{_,_,_,_,same,_,_}}):
      Bool.pick(Maybe<&2,C.Claim>,String.eq(digest,same),Some{claim},None{})
    case _: None{}

def confirm(found: Map<&2,C.Slot> & C.Slot) -> Maybe<&2,C.Claim>:
  match found:
    case (table,C.Observed{C.Claim{+session,at,+event,kind,+digest,ref,record}}):
      unique(Map.get(C.Slot,C.Empty{},table,event_key(session,event)),C.Claim{session,at,event,kind,digest,ref,record},digest)
    case _: None{}

def verified(table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference) -> Maybe<&2,C.Claim>:
  match ref:
    case E.Reference{_,_,_,_,digest}: confirm(Map.get(C.Slot,C.Empty{},table,charge_key(session,at,digest)))

def locator(claim: Maybe<&2,C.Claim>) -> Maybe<&2,E.Reference>:
  match claim:
    case Some{C.Claim{_,_,_,_,_,ref,_}}: Some{ref}
    case None{}: None{}

def find(table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference) -> Maybe<&2,E.Reference>:
  locator(verified(table,session,at,ref))

def before(native_at: Nat, clock: Maybe<&2,Nat>, total: Maybe<&2,Nat>, digest: String) -> R.Prior:
  match clock total:
    case Some{1n+prior_at} Some{1n+prior_total}:
      +valid = Bool.and(Nat.is_lt(Nat.add(prior_at,1n),native_at),Nat.is_eq(String.length(digest),64n))
      Bool.pick(R.Prior,valid,R.Prior{Nat.add(prior_total,1n),""},R.NoPrior{})
    case _ _: R.NoPrior{}

def matches_charge(+prior: R.Prior, total: Maybe<&2,Nat>, delta: Maybe<&2,Nat>) -> R.Prior:
  match prior total delta:
    case R.Prior{before,_} Some{+after} Some{1n+count}:
      +delta = Nat.add(count,1n)
      +reconciles = Bool.and(Nat.is_le(delta,after),Nat.is_eq(before,Nat.sub(after,delta)))
      Bool.pick(R.Prior,reconciles,prior,R.NoPrior{})
    case _ _ _: R.NoPrior{}

def prior_for_charge(claim: Maybe<&2,C.Claim>, +charge: W.Value) -> R.Prior:
  match claim:
    case Some{C.Claim{_,native_at,_,_,_,_,+record}}:
      +prior = before(native_at,W.clock(record,"priorUsageMs"),W.clock(record,"priorCumulative"),W.field(record,"priorUsageSha256"))
      matches_charge(prior,W.clock(W.at(charge,"cumulative"),"total_tokens"),W.clock(W.at(charge,"last"),"total_tokens"))
    case None{}: R.NoPrior{}

def observed_prior(table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference, charge: W.Value) -> R.Prior:
  prior_for_charge(verified(table,session,at,ref),charge)

def priced_clock(decision: R.Decision, table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference) -> Maybe<&2,E.Reference>:
  match decision:
    case R.Count{P.Estimated{amount},False{}}:
      Bool.pick(Maybe<&2,E.Reference>,Nat.is_gt(amount,0n),find(table,session,at,ref),None{})
    case _: None{}


type QuietWindow is Data:
  QuietWindow{after: Nat, before: Nat}

def window(prior: R.Prior, floor: Maybe<&2,Nat>, native_at: Nat) -> Maybe<&2,QuietWindow>:
  match prior floor:
    case R.Prior{_,_} Some{at}: Some{QuietWindow{at,native_at}}
    case _ _: None{}

def without_charges(claim: Maybe<&2,C.Claim>, decision: R.Decision, total: Maybe<&2,Nat>, delta: Nat) -> Maybe<&2,QuietWindow>:
  match claim decision:
    case Some{C.Claim{_,+native_at,_,_,_,_,+record}} R.Count{P.Estimated{1n+_},False{}}:
      +clock = W.clock(record,"priorUsageMs")
      +prior = before(native_at,clock,W.clock(record,"priorCumulative"),W.field(record,"priorUsageSha256"))
      window(matches_charge(prior,total,Some{delta}),clock,native_at)
    case _ _: None{}

def quiet_window(table: Map<&2,C.Slot>, session: String, at: Nat, ref: E.Reference, decision: R.Decision,
    total: Maybe<&2,Nat>, delta: Nat) -> Maybe<&2,QuietWindow>:
  without_charges(verified(table,session,at,ref),decision,total,delta)
