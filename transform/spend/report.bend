import Base
import ../runtime/json.bend as W
import ../runtime/event.bend as E
import ./reconcile.bend as R
import ./attribution.bend as A
import ../activity-spans.bend as S

type Claim is Data:
  Claim{session: String, at: Nat, event: String, kind: String, digest: String, ref: E.Reference, record: W.Value}

type Slot is Data:
  Empty{}
  Observed{claim: Claim}
  Conflict{}

type Index is Data:
  Index{slots: Map<&2,Slot>, unknown: Nat}

type Sample is Data:
  Sample{session: String, at: Nat, event: String, ref: E.Reference, decision: R.Decision,
    activity: A.Activity, actionRef: Maybe<&2,E.Reference>, usage: Usage}

type Usage is Data:
  Usage{provider: String, tokens: Nat}

def reported(provider: String, tokens: Maybe<&2,Nat>) -> Usage:
  match tokens:
    case Some{tokens}: Usage{provider,tokens}
    case None{}: Usage{provider,0n}

def usage(+record: W.Value) -> Usage:
  reported(W.prefer(W.field(record,"provider"),"Unknown"),W.clock(W.at(record,"last"),"total_tokens"))

type Session is Data:
  Session{owner: String, previous: R.Prior, activity: A.Activity, actionRef: Maybe<&2,E.Reference>}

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

def action_input(tool: String, record: W.Value) -> String:
  match tool:
    case "": ""
    case _: W.field(record,"toolInput")

def action_preview(same_tool: Bool, same_input: Bool, input: String, prior_input: String,
    current: Claim, previous: Claim) -> Slot:
  match same_tool same_input input prior_input:
    case True{} True{} _ _: choose_reference(current,previous)
    case True{} False{} "" _: Observed{previous}
    case True{} False{} _ "": Observed{current}
    case _ _ _ _: Conflict{}

def action_projection(+tool: String, +input: String, +prior_tool: String, +prior_input: String,
    current: Claim, previous: Claim) -> Slot:
  match tool prior_tool:
    case "" "": choose_reference(current,previous)
    case "" _: Observed{previous}
    case _ "": Observed{current}
    case tool prior_tool:
      action_preview(String.eq(tool,prior_tool),String.eq(input,prior_input),input,prior_input,current,previous)

def action_revision(same_clock: Bool, +record: W.Value, +prior_record: W.Value, current: Claim, previous: Claim) -> Slot:
  match same_clock:
    case False{}: Conflict{}
    case True{}:
      +tool = W.field(record,"toolName")
      +prior_tool = W.field(prior_record,"toolName")
      action_projection(tool,action_input(tool,record),prior_tool,action_input(prior_tool,prior_record),current,previous)

def deduplicate(prior: Slot, claim: Claim) -> Slot:
  match prior claim:
    case Observed{Claim{p,+u,f,l,h,prior,+q}} Claim{s,+t,e,"function_call",d,ref,+r}:
      action_revision(Nat.is_eq(t,u),r,q,Claim{s,t,e,"function_call",d,ref,r},Claim{p,u,f,l,h,prior,q})
    case Observed{Claim{p,u,+f,l,+h,prior,q}} Claim{s,t,+e,k,+d,ref,r}:
      Bool.pick(Slot,Bool.and(String.eq(e,f),String.eq(d,h)),
        choose_reference(Claim{s,t,e,k,d,ref,r},Claim{p,u,f,l,h,prior,q}),Conflict{})
    case Empty{} claim: Observed{claim}
    case _ _: Conflict{}

def add(found: Map<&2,Slot> & Slot, key: String, +claim: Claim, unknown: Nat) -> Index:
  match found:
    case (slots,prior): Index{Map.set(&2,Slot,slots,key,deduplicate(prior,claim)),unknown}

def identity(kind: String, at: Nat, event: String) -> String:
  match kind:
    case "token_count": W.key("usage",Nat.show(at))
    case _: W.key("action",event)

def ingest(decoded: Slot, indexed: Index) -> Index:
  match decoded indexed:
    case Observed{Claim{+session,+at,+event,+kind,digest,ref,record}} Index{slots,unknown}:
      +key = W.key(session,identity(kind,at,event))
      add(Map.get(Slot,Empty{},slots,key),key,Claim{session,at,event,kind,digest,ref,record},unknown)
    case _ Index{slots,unknown}: Index{slots,Nat.add(unknown,1n)}

def accepts(source: String, kind: String, +row: W.Value, +ref: W.Value, indexed: Index) -> Index:
  match source kind:
    case "codex_history" "token_count": ingest(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),indexed)
    case "codex_history" "function_call": ingest(identify(row,ref,W.clock(row,"timestampMs"),W.clock(ref,"version")),indexed)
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
    case Claim{+s,+t,+e,+k,_,_,_} Claim{+u,+v,+f,+l,_,_,_}:
      +same_time = Bool.pick(Bool,String.eq(k,l),String.is_lt(e,f),String.is_lt(k,l))
      Bool.pick(Bool,String.eq(s,u),Bool.pick(Bool,Nat.is_eq(t,v),same_time,Nat.is_lt(t,v)),String.is_lt(s,u))

def remember(total: Maybe<&2,Nat>, last: String, +prior: R.Prior) -> R.Prior:
  match total prior:
    case Some{n} R.NoPrior{}: R.Prior{n,last}
    case Some{+n} R.Prior{+old,prev}:
      Bool.pick(R.Prior,Nat.is_gt(n,old),R.Prior{n,last},R.Prior{old,prev})
    case _ prior: prior

def next_prior(+record: W.Value, prior: R.Prior) -> R.Prior:
  remember(W.clock(W.at(record,"cumulative"),"total_tokens"),R.signature(W.at(record,"last")),prior)

def keep_reference(current: Maybe<&2,E.Reference>, first: E.Reference) -> Maybe<&2,E.Reference>:
  match current:
    case None{}: Some{first}
    case Some{ref}: Some{ref}

def observed_action(+record: W.Value) -> A.Activity:
  A.observed(W.field(record,"toolName"),W.field(record,"toolInput"))

def next_sample(+sample: Sample, +inside: Bool, +samples: List<&2,Sample>) -> List<&2,Sample>:
  Bool.pick(List<&2,Sample>,inside,sample <> samples,samples)

def session_for(+owner: String, state: Session) -> Session:
  match state:
    case Session{+current,prior,activity,ref}:
      Bool.pick(Session,String.eq(owner,current),Session{current,prior,activity,ref},
        Session{owner,R.NoPrior{},A.NoAction{},None{}})

type Prepared is Data:
  Prepared{state: Session, samples: List<&2,Sample>}

def reconcile_usage(+decision: R.Decision, +owner: String, at: Nat, event: String, ref: E.Reference,
    +record: W.Value, +prior: R.Prior, +activity: A.Activity, +action_ref: Maybe<&2,E.Reference>, inside: Bool,
    samples: List<&2,Sample>) -> Prepared:
  match decision:
    case R.Repeated{}:
      Prepared{Session{owner,prior,activity,action_ref},
        next_sample(Sample{owner,at,event,ref,R.Repeated{},A.NoAction{},None{},usage(record)},inside,samples)}
    case R.Count{estimated,False{}}:
      Prepared{Session{owner,next_prior(record,prior),A.NoAction{},None{}},
        next_sample(Sample{owner,at,event,ref,R.Count{estimated,False{}},activity,action_ref,usage(record)},inside,samples)}
    case decision:
      Prepared{Session{owner,next_prior(record,prior),A.NoAction{},None{}},
        next_sample(Sample{owner,at,event,ref,decision,A.NoAction{},None{},usage(record)},inside,samples)}

def accumulate(kind: String, state: Session, at: Nat, event: String, +ref: E.Reference, +record: W.Value,
    inside: Bool, samples: List<&2,Sample>) -> Prepared:
  match kind state:
    case "function_call" Session{owner,prior,activity,first}:
      Prepared{Session{owner,prior,A.merge(activity,observed_action(record)),keep_reference(first,ref)},samples}
    case _ Session{owner,+prior,activity,first}:
      reconcile_usage(R.reconcile(prior,record),owner,at,event,ref,record,prior,activity,first,inside,samples)

def prepare(claims: List<&2,Claim>, +from: Nat, +cutoff: Nat, result: Prepared) -> List<&2,Sample>:
  match claims result:
    case [] Prepared{_,samples}: List.reverse(&2,Sample,samples)
    case Claim{owner,+at,event,kind,_,ref,record} <> rest Prepared{state,samples}:
      prepare(rest,from,cutoff,accumulate(kind,session_for(owner,state),at,event,ref,record,
        Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff)),samples))

def summarize(found: List<&2,Claim> & Nat, +from: Nat, +cutoff: Nat, partial: Bool) -> Report:
  match found:
    case (claims,+unknown):
      Report{from,cutoff,Bool.or(partial,Nat.is_gt(unknown,0n)),unknown,
        prepare(S.sort(~Claim,~claim_before,claims),from,cutoff,Prepared{Session{"",R.NoPrior{},A.NoAction{},None{}},[]})}

def report_index(indexed: Index, from: Nat, cutoff: Nat, partial: Bool) -> Report:
  match indexed:
    case Index{slots,unknown}: summarize(collect(Map.values(&2,Slot,slots),[],unknown),from,cutoff,partial)

def report(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  report_index(index(rows,Index{Map.new(&2,Slot),0n}),from,cutoff,partial)
