import Base
import ../runtime/json.bend as W
import ../runtime/event.bend as E
import ./reconcile.bend as R
import ./attribution.bend as A
import ./votes.bend as V
import ./report/claims.bend as Claims
import ./report/provider-usage.bend as Provider
import ../activity-spans.bend as S

type Sample is Data:
  Sample{session: String, at: Nat, event: String, ref: E.Reference, decision: R.Decision,
    activity: A.Activity, actionRef: Maybe<&2,E.Reference>, usage: Usage, singleAction: Maybe<&2,String>, purpose: String}

type Usage is Data:
  Usage{provider: String, tokens: Nat, cumulative: Maybe<&2,Nat>}

def reported(tokens: Maybe<&2,Nat>) -> Nat:
  match tokens:
    case Some{tokens}: tokens
    case None{}: 0n

def usage(+record: W.Value) -> Usage:
  Usage{W.prefer(W.field(record,"provider"),"Unknown"),
    reported(W.clock(W.at(record,"last"),"total_tokens")),W.clock(W.at(record,"cumulative"),"total_tokens")}

type Actions is Data:
  Actions{turn: String, multipleTurns: Bool, activity: A.Activity, reference: Maybe<&2,E.Reference>,
    singleAction: Maybe<&2,String>, votes: V.Votes}

type Session is Data:
  Session{owner: String, previous: R.Prior, actions: Actions, unsafe: Bool}

type Report is Data:
  Report{from: Nat, cutoff: Nat, partial: Bool, sourcePartial: Bool, unknown: Nat, samples: List<&2,Sample>}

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
  Actions{"",False{},A.NoAction{},None{},None{},V.empty()}

def first_action(first: Maybe<&2,E.Reference>, current: Maybe<&2,String>) -> Maybe<&2,String>:
  match first:
    case None{}: current
    case Some{_}: None{}

def tool_actions(present: Actions) -> Actions:
  match present:
    case Actions{_,_,A.ModelResponse{_},_,_,_}: no_actions()
    case actions: actions

def add_action(present: Actions, +record: W.Value, +ref: E.Reference) -> Actions:
  match present:
    case Actions{+prior,multiple,activity,+first,_,votes}:
      +turn = W.field(record,"turnId")
      +call = W.field(record,"callId")
      +change = Claims.different_turn(prior,turn)
      +observed = observed_action(record)
      +single = Bool.pick(Maybe<&2,String>,Bool.and(W.named(turn),W.named(call)),Some{call},None{})
      Bool.pick(Actions,change,Actions{turn,True{},observed,Some{ref},single,V.observe(record,V.empty())},
        Actions{W.prefer(turn,prior),multiple,A.merge(activity,observed),keep_reference(first,ref),
          first_action(first,single),V.observe(record,votes)})

def add_response(present: Actions, +turn: String, at: Nat, ref: E.Reference) -> Actions:
  match present:
    case Actions{_,_,A.NoAction{},_,_,_}:
      Bool.pick(Actions,W.named(turn),Actions{turn,False{},A.ModelResponse{at},Some{ref},None{},V.empty()},no_actions())
    case actions: actions

def scoped_actions(+turn: String, at: Nat, existing: Actions, prior: R.Prior) -> Actions:
  match existing prior:
    case Actions{_,_,A.ModelResponse{_},_,_,_} R.NoPrior{}: no_actions()
    case Actions{+scope,_,A.ModelResponse{+response_at},ref,_,_} _:
      Bool.pick(Actions,Bool.and(String.eq(scope,turn),Nat.is_lt(response_at,at)),
        Actions{scope,False{},A.ModelResponse{response_at},ref,None{},V.empty()},no_actions())
    case Actions{+scope,+multiple,activity,ref,single,votes} _:
      Bool.pick(Actions,Claims.different_turn(scope,turn),Actions{"",False{},A.TurnMismatch{},None{},None{},V.empty()},
        Bool.pick(Actions,Bool.and(multiple,Bool.not(W.named(turn))),Actions{"",False{},A.AmbiguousTurn{},None{},None{},V.empty()},
          Actions{scope,multiple,activity,ref,
            Bool.pick(Maybe<&2,String>,Bool.and(W.named(turn),Bool.not(multiple)),single,None{}),votes}))

def session_for(+owner: String, state: Session) -> Session:
  match state:
    case Session{+current,prior,actions,unsafe}:
      Bool.pick(Session,String.eq(owner,current),Session{current,prior,actions,unsafe},
        Session{owner,R.NoPrior{},no_actions(),False{}})

type Prepared is Data:
  Prepared{state: Session, samples: List<&2,Sample>}

def priced_sample(owner: String, at: Nat, event: String, ref: E.Reference, decision: R.Decision,
    usage: Usage, unsafe: Bool, actions: Actions) -> Sample:
  match unsafe actions:
    case True{} _: Sample{owner,at,event,ref,decision,A.AmbiguousTurn{},None{},usage,None{},""}
    case False{} Actions{_,_,activity,action_ref,single,votes}:
      Sample{owner,at,event,ref,decision,activity,action_ref,usage,single,V.winner(votes,False{})}

def reconcile_usage(+decision: R.Decision, +owner: String, +at: Nat, event: String, ref: E.Reference,
    +record: W.Value, +prior: R.Prior, actions: Actions, unsafe: Bool, inside: Bool,
    samples: List<&2,Sample>) -> Prepared:
  match decision:
    case R.Repeated{}:
      Prepared{Session{owner,prior,actions,unsafe},
        next_sample(Sample{owner,at,event,ref,R.Repeated{},A.NoAction{},None{},usage(record),None{},""},inside,samples)}
    case R.Count{estimated,False{}}:
      Prepared{Session{owner,next_prior(record,prior),no_actions(),False{}},
        next_sample(priced_sample(owner,at,event,ref,R.Count{estimated,False{}},usage(record),unsafe,
          scoped_actions(W.field(record,"turnId"),at,actions,prior)),inside,samples)}
    case decision:
      Prepared{Session{owner,next_prior(record,prior),no_actions(),False{}},
        next_sample(Sample{owner,at,event,ref,decision,A.NoAction{},None{},usage(record),None{},""},inside,samples)}

def accumulate(kind: String, state: Session, at: Nat, event: String, +ref: E.Reference, +record: W.Value,
    inside: Bool, covered: Bool, samples: List<&2,Sample>) -> Prepared:
  match kind state covered:
    case "function_call" Session{owner,prior,actions,unsafe} _:
      Prepared{Session{owner,prior,add_action(tool_actions(actions),record,ref),unsafe},samples}
    case "assistant_response" Session{owner,prior,actions,unsafe} True{}:
      Prepared{Session{owner,prior,add_response(actions,W.field(record,"turnId"),at,ref),unsafe},samples}
    case "assistant_response" session False{}: Prepared{session,samples}
    case "token_count_compaction" Session{+owner,prior,actions,unsafe} complete:
      +decision = R.compaction(W.clock(W.at(record,"last"),"total_tokens"),record)
      +activity = Bool.pick(A.Activity,complete,A.ContextCompaction{},A.NoAction{})
      Prepared{Session{owner,prior,actions,unsafe},
        next_sample(Sample{owner,at,event,ref,decision,activity,Some{ref},usage(record),None{},""},inside,samples)}
    case "action_conflict" Session{owner,prior,actions,_} _:
      Prepared{Session{owner,prior,actions,True{}},samples}
    case _ Session{owner,+prior,actions,unsafe} _:
      reconcile_usage(R.reconcile(prior,record),owner,at,event,ref,record,prior,actions,unsafe,inside,samples)

def anchored(state: Session, kind: String, at: Nat, ref: E.Reference, record: W.Value, covered: Bool, providers: Map<&2,Claims.Slot>) -> Session:
  match state kind covered:
    case Session{+session,R.NoPrior{},actions,unsafe} "token_count" True{}:
      Session{session,Provider.observed_prior(providers,session,at,ref,record),actions,unsafe}
    case state _ _: state

def prepare(claims: List<&2,Claims.Claim>, +from: Nat, +cutoff: Nat, +covered: Bool,
    +providers: Map<&2,Claims.Slot>, result: Prepared) -> List<&2,Sample>:
  match claims result:
    case [] Prepared{_,samples}: List.reverse(&2,Sample,samples)
    case Claims.Claim{owner,+at,event,+kind,_,+ref,+record} <> rest Prepared{state,samples}:
      +current = anchored(session_for(owner,state),kind,at,ref,record,covered,providers)
      prepare(rest,from,cutoff,covered,providers,accumulate(kind,current,at,event,ref,record,
        Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff)),covered,samples))

def summarize(found: List<&2,Claims.Claim> & Nat, +from: Nat, +cutoff: Nat, +partial: Bool,
    providers: Map<&2,Claims.Slot>) -> Report:
  match found:
    case (claims,+unknown):
      +incomplete = Bool.or(partial,Nat.is_gt(unknown,0n))
      Report{from,cutoff,incomplete,partial,unknown,
        prepare(S.sort(~Claims.Claim,~Claims.claim_before,claims),from,cutoff,Bool.not(incomplete),providers,
          Prepared{Session{"",R.NoPrior{},no_actions(),False{}},[]})}

def report_index(indexed: Claims.Index, from: Nat, cutoff: Nat, partial: Bool, providers: Map<&2,Claims.Slot>) -> Report:
  match indexed:
    case Claims.Index{slots,unknown}: summarize(Claims.collect(Map.values(&2,Claims.Slot,slots),[],unknown),from,cutoff,partial,providers)

def with_provider(sample: Sample, witness: Maybe<&2,E.Reference>) -> Sample:
  match sample witness:
    case Sample{session,at,event,ref,result,_,_,usage,_,purpose} Some{provider_ref}:
      Sample{session,at,event,ref,result,A.ProviderRequest{},Some{provider_ref},usage,None{},purpose}
    case sample _: sample

def annotate(samples: List<&2,Sample>, +providers: Map<&2,Claims.Slot>, result: List<&2,Sample>) -> List<&2,Sample>:
  match samples:
    case []: List.reverse(&2,Sample,result)
    case Sample{+session,+at,event,+ref,R.Count{estimate,False{}},A.NoAction{},None{},usage,None{},purpose} <> rest:
      +sample = with_provider(Sample{session,at,event,ref,R.Count{estimate,False{}},A.NoAction{},None{},usage,None{},purpose},
        Provider.find(providers,session,at,ref))
      annotate(rest,providers,sample <> result)
    case sample <> rest: annotate(rest,providers,sample <> result)

def provider_evidence(report: Report, providers: Map<&2,Claims.Slot>) -> Report:
  match report:
    case Report{from,cutoff,False{},source_partial,unknown,samples}:
      Report{from,cutoff,False{},source_partial,unknown,annotate(samples,providers,[])}
    case _: report

def report_with_provider(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>, providers: Map<&2,Claims.Slot>) -> Report:
  report_index(Claims.index(rows,Claims.Index{Map.new(&2,Claims.Slot),0n}),from,cutoff,partial,providers)

def report(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  report_with_provider(from,cutoff,partial,rows,Map.new(&2,Claims.Slot))
