import Base
import ../runtime/json.bend as W
import ../runtime/event.bend as E
import ./reconcile.bend as R

type Claim is Data:
  Claim{session: String, at: Nat, event: String, digest: String, ref: E.Reference, record: W.Value}

type Slot is Data:
  Empty{}
  Observed{claim: Claim}
  Conflict{}

type Index is Data:
  Index{slots: Map<&2,Slot>, unknown: Nat}

type Sample is Data:
  Sample{session: String, at: Nat, event: String, ref: E.Reference, decision: R.Decision}

type Report is Data:
  Report{from: Nat, cutoff: Nat, partial: Bool, unknown: Nat, samples: List<&2,Sample>}

def identify(+record: W.Value, +ref: W.Value, clock: Maybe<&2,Nat>, version: Maybe<&2,Nat>) -> Slot:
  match clock version:
    case Some{1n+at} Some{1n}:
      +session = W.field(record,"sessionId")
      +event = W.field(record,"eventId")
      +digest = W.field(ref,"lineSha256")
      +timestamp = W.field(ref,"timestampNs")
      +valid = Bool.and(W.named(session),Bool.and(W.named(event),Bool.and(W.named(digest),W.named(timestamp))))
      locator : E.Reference = E.Reference{1n,"codex_history",W.field(W.at(ref,"labels"),"plow_hour"),timestamp,digest}
      Bool.pick(Slot,valid,Observed{Claim{session,Nat.add(at,1n),event,digest,locator,record}},Empty{})
    case _ _: Empty{}

def deduplicate(value: Slot, prior: Slot, +claim: Claim) -> Slot:
  match value prior:
    case Observed{Claim{_,_,event,digest,_,_}} Observed{Claim{_,_,old_event,old_digest,_,_}}:
      Bool.pick(Slot,Bool.and(String.eq(event,old_event),String.eq(digest,old_digest)),Observed{claim},Conflict{})
    case _ Empty{}: Observed{claim}
    case _ _: Conflict{}

def add(found: Map<&2,Slot> & Slot, key: String, +claim: Claim, unknown: Nat) -> Index:
  match found:
    case (slots,prior): Index{Map.set(&2,Slot,slots,key,deduplicate(Observed{claim},prior,claim)),unknown}

def ingest(decoded: Slot, indexed: Index) -> Index:
  match decoded indexed:
    case Observed{Claim{+session,+at,event,digest,ref,record}} Index{slots,unknown}:
      +key = W.key(session,Nat.show(at))
      add(Map.get(Slot,Empty{},slots,key),key,Claim{session,at,event,digest,ref,record},unknown)
    case _ Index{slots,unknown}: Index{slots,Nat.add(unknown,1n)}

def accepts(source: String, kind: String, +row: W.Value, +ref: W.Value, indexed: Index) -> Index:
  match source kind:
    case "codex_history" "token_count": ingest(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),indexed)
    case _ _: indexed

def index(rows: List<&2,W.InputRow>, indexed: Index) -> Index:
  match rows:
    case []: indexed
    case W.InputRow{_,+envelope} <> rest:
      +ref = W.at(envelope,"reference")
      +record = W.at(envelope,"record")
      index(rest,accepts(W.field(W.at(ref,"labels"),"plow_source"),W.field(record,"kind"),record,ref,indexed))

def collect(slots: List<&2,Slot>, +claims: List<&2,Claim>, +unknown: Nat) -> List<&2,Claim> & Nat:
  match slots:
    case []: (claims,unknown)
    case Observed{claim} <> rest: collect(rest,claim <> claims,unknown)
    case _ <> rest: collect(rest,claims,Nat.add(unknown,1n))

def claim_before(a: Claim, b: Claim) -> Bool:
  match a b:
    case Claim{+s,t,_,_,_,_} Claim{+u,v,_,_,_,_}:
      Bool.pick(Bool,String.eq(s,u),Nat.is_lt(t,v),String.is_lt(s,u))

def remember(total: Maybe<&2,Nat>, last: String, +prior: R.Prior) -> R.Prior:
  match total prior:
    case Some{n} R.NoPrior{}: R.Prior{n,last}
    case Some{+n} R.Prior{+old,prev}:
      Bool.pick(R.Prior,Nat.is_gt(n,old),R.Prior{n,last},R.Prior{old,prev})
    case _ prior: prior

def next_prior(+record: W.Value, prior: R.Prior) -> R.Prior:
  remember(W.clock(W.at(record,"cumulative"),"total_tokens"),R.signature(W.at(record,"last")),prior)

def prepare(claims: List<&2,Claim>, +session: String, +prior: R.Prior, +from: Nat, +cutoff: Nat,
    +samples: List<&2,Sample>) -> List<&2,Sample>:
  match claims:
    case []: List.reverse(&2,Sample,samples)
    case Claim{+owner,+at,event,_,ref,+record} <> rest:
      +same = Bool.pick(R.Prior,String.eq(owner,session),prior,R.NoPrior{})
      +inside = Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff))
      sample : Sample = Sample{owner,at,event,ref,R.reconcile(same,record)}
      prepare(rest,owner,next_prior(record,same),from,cutoff,
        Bool.pick(List<&2,Sample>,inside,sample <> samples,samples))

def summarize(found: List<&2,Claim> & Nat, +from: Nat, +cutoff: Nat, partial: Bool) -> Report:
  match found:
    case (claims,+unknown):
      Report{from,cutoff,Bool.or(partial,Nat.is_gt(unknown,0n)),unknown,
        prepare(List.sort(~Claim,~claim_before,claims),"",R.NoPrior{},from,cutoff,[])}

def report_index(indexed: Index, from: Nat, cutoff: Nat, partial: Bool) -> Report:
  match indexed:
    case Index{slots,unknown}: summarize(collect(Map.values(&2,Slot,slots),[],unknown),from,cutoff,partial)

def report(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  report_index(index(rows,Index{Map.new(&2,Slot),0n}),from,cutoff,partial)
