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
    activity: A.Activity, actionRef: Maybe<&2,E.Reference>, usage: Usage, singleAction: Maybe<&2,String>}

type Usage is Data:
  Usage{provider: String, tokens: Nat}

def reported(provider: String, tokens: Maybe<&2,Nat>) -> Usage:
  match tokens:
    case Some{tokens}: Usage{provider,tokens}
    case None{}: Usage{provider,0n}

def usage(+record: W.Value) -> Usage:
  reported(W.prefer(W.field(record,"provider"),"Unknown"),W.clock(W.at(record,"last"),"total_tokens"))

type Actions is Data:
  Actions{turn: String, multipleTurns: Bool, activity: A.Activity, reference: Maybe<&2,E.Reference>,
    singleAction: Maybe<&2,String>}

type Session is Data:
  Session{owner: String, previous: R.Prior, actions: Actions}

type Report is Data:
  Report{from: Nat, cutoff: Nat, partial: Bool, sourcePartial: Bool, unknown: Nat, samples: List<&2,Sample>}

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

def action_reference(current: Claim, previous: Claim, turn: String, prior_turn: String) -> Slot:
  match turn prior_turn:
    case "" "": choose_reference(current,previous)
    case "" _: Observed{previous}
    case _ "": Observed{current}
    case _ _: choose_reference(current,previous)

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
    case _ _ _ _: Conflict{}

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
    case False{}: Conflict{}
    case True{}:
      +tool = W.field(record,"toolName")
      +prior_tool = W.field(prior_record,"toolName")
      action_projection(tool,action_input(tool,record),prior_tool,action_input(prior_tool,prior_record),turn,prior_turn,current,previous)

def action_revision(same_clock: Bool, +record: W.Value, +prior_record: W.Value, current: Claim, previous: Claim) -> Slot:
  +turn = W.field(record,"turnId")
  +prior_turn = W.field(prior_record,"turnId")
  compatible_action(Bool.and(same_clock,Bool.not(different_turn(turn,prior_turn))),
    record,prior_record,turn,prior_turn,current,previous)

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

def no_actions() -> Actions:
  Actions{"",False{},A.NoAction{},None{},None{}}

def first_action(first: Maybe<&2,E.Reference>, current: Maybe<&2,String>) -> Maybe<&2,String>:
  match first:
    case None{}: current
    case Some{_}: None{}

def add_action(present: Actions, +record: W.Value, +ref: E.Reference) -> Actions:
  match present:
    case Actions{+prior,multiple,activity,+first,_}:
      +turn = W.field(record,"turnId")
      +call = W.field(record,"callId")
      +change = different_turn(prior,turn)
      +observed = observed_action(record)
      +single = Bool.pick(Maybe<&2,String>,Bool.and(W.named(turn),W.named(call)),Some{call},None{})
      Bool.pick(Actions,change,Actions{turn,True{},observed,Some{ref},single},
        Actions{W.prefer(turn,prior),multiple,A.merge(activity,observed),keep_reference(first,ref),
          first_action(first,single)})

def scoped_actions(+turn: String, existing: Actions) -> Actions:
  match existing:
    case Actions{+scope,+multiple,activity,ref,single}:
      Bool.pick(Actions,different_turn(scope,turn),Actions{"",False{},A.TurnMismatch{},None{},None{}},
        Bool.pick(Actions,Bool.and(multiple,Bool.not(W.named(turn))),Actions{"",False{},A.AmbiguousTurn{},None{},None{}},
          Actions{scope,multiple,activity,ref,
            Bool.pick(Maybe<&2,String>,Bool.and(W.named(turn),Bool.not(multiple)),single,None{})}))

def session_for(+owner: String, state: Session) -> Session:
  match state:
    case Session{+current,prior,actions}:
      Bool.pick(Session,String.eq(owner,current),Session{current,prior,actions},
        Session{owner,R.NoPrior{},no_actions()})

type Prepared is Data:
  Prepared{state: Session, samples: List<&2,Sample>}

def priced_sample(owner: String, at: Nat, event: String, ref: E.Reference, decision: R.Decision,
    usage: Usage, actions: Actions) -> Sample:
  match actions:
    case Actions{_,_,activity,action_ref,single}: Sample{owner,at,event,ref,decision,activity,action_ref,usage,single}

def reconcile_usage(+decision: R.Decision, +owner: String, at: Nat, event: String, ref: E.Reference,
    +record: W.Value, +prior: R.Prior, actions: Actions, inside: Bool,
    samples: List<&2,Sample>) -> Prepared:
  match decision:
    case R.Repeated{}:
      Prepared{Session{owner,prior,actions},
        next_sample(Sample{owner,at,event,ref,R.Repeated{},A.NoAction{},None{},usage(record),None{}},inside,samples)}
    case R.Count{estimated,False{}}:
      Prepared{Session{owner,next_prior(record,prior),no_actions()},
        next_sample(priced_sample(owner,at,event,ref,R.Count{estimated,False{}},usage(record),
          scoped_actions(W.field(record,"turnId"),actions)),inside,samples)}
    case decision:
      Prepared{Session{owner,next_prior(record,prior),no_actions()},
        next_sample(Sample{owner,at,event,ref,decision,A.NoAction{},None{},usage(record),None{}},inside,samples)}

def accumulate(kind: String, state: Session, at: Nat, event: String, +ref: E.Reference, +record: W.Value,
    inside: Bool, samples: List<&2,Sample>) -> Prepared:
  match kind state:
    case "function_call" Session{owner,prior,actions}:
      Prepared{Session{owner,prior,add_action(actions,record,ref)},samples}
    case _ Session{owner,+prior,actions}:
      reconcile_usage(R.reconcile(prior,record),owner,at,event,ref,record,prior,actions,inside,samples)

def prepare(claims: List<&2,Claim>, +from: Nat, +cutoff: Nat, result: Prepared) -> List<&2,Sample>:
  match claims result:
    case [] Prepared{_,samples}: List.reverse(&2,Sample,samples)
    case Claim{owner,+at,event,kind,_,ref,record} <> rest Prepared{state,samples}:
      prepare(rest,from,cutoff,accumulate(kind,session_for(owner,state),at,event,ref,record,
        Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff)),samples))

def summarize(found: List<&2,Claim> & Nat, +from: Nat, +cutoff: Nat, +partial: Bool) -> Report:
  match found:
    case (claims,+unknown):
      Report{from,cutoff,Bool.or(partial,Nat.is_gt(unknown,0n)),partial,unknown,
        prepare(S.sort(~Claim,~claim_before,claims),from,cutoff,Prepared{Session{"",R.NoPrior{},no_actions()},[]})}

def report_index(indexed: Index, from: Nat, cutoff: Nat, partial: Bool) -> Report:
  match indexed:
    case Index{slots,unknown}: summarize(collect(Map.values(&2,Slot,slots),[],unknown),from,cutoff,partial)

def report(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  report_index(index(rows,Index{Map.new(&2,Slot),0n}),from,cutoff,partial)
