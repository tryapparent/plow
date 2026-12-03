import Base
import ./score.bend as S
import ../ci-verifier/trend.bend as Trend

type Action is Data:
  Action{id: String, evidence: String, tool: String, start: Nat, end: Nat}

type Group is Data:
  Group{session: String, id: String, run: String, evidence: String,
    start: Nat, end: Nat, run_start: Nat, run_end: Nat, status: String,
    codex_gap: Bool, actions: List<&2,Action>}

type Snapshot is Data:
  Snapshot{cutoff: Nat, start: Nat, partial: Bool, groups: List<&2,Group>}

type Sample is Data:
  Sample{session: String, group: String, run: String, evidence: String,
    anchor: Nat, actions: List<&2,Action>}

type Cohort is Data:
  Cohort{coverage: String, cutoff: Nat, count: Nat, doubled_median: Maybe<&2,Nat>, samples: List<&2,Sample>}

def first_long(actions: List<&2,Action>) -> Nat:
  match actions:
    case []: 0n
    case Action{_,_,_,+start,end} <> rest:
      Bool.pick(Nat,Nat.is_ge(Nat.sub(end,start),30000n),start,first_long(rest))

def selected_actions(+from: Nat, +until: Nat, actions: List<&2,Action>) -> List<&2,Action>:
  match actions:
    case []: []
    case Action{id,evidence,tool,+start,end} <> rest:
      +tail = selected_actions(from,until,rest)
      Bool.pick(List<&2,Action>,Bool.and(Nat.is_le(from,start),Nat.is_lt(start,until)),
        Action{id,evidence,tool,start,end} <> tail,tail)

def uses(+tool: String, actions: List<&2,Action>) -> Bool:
  match actions:
    case []: False{}
    case Action{_,_,name,_,_} <> rest: Bool.or(String.eq(name,tool),uses(tool,rest))

def exact_actions(actions: List<&2,Action>) -> Bool:
  match actions:
    case []: True{}
    case Action{id,evidence,+tool,start,end} <> rest:
      S.all([Bool.not(String.is_empty(id)),Bool.not(String.is_empty(evidence)),
        Bool.or(String.eq(tool,"wait"),String.eq(tool,"exec")),Nat.is_le(start,end),exact_actions(rest)])

def eligible(+actions: List<&2,Action>, mixed: Bool) -> Bool:
  S.all([exact_actions(actions),uses("wait",actions),Bool.not(Bool.xor(uses("exec",actions),mixed))])

def sample_if(valid: Bool, sample: Sample) -> Maybe<&2,Sample>:
  match valid:
    case True{}: Some{sample}
    case False{}: None{}

def by_start(a: Action, b: Action) -> Bool:
  match a b:
    case Action{id,_,_,+x,_} Action{other,_,_,+y,_}:
      Bool.pick(Bool,Nat.is_eq(x,y),String.is_lt(id,other),Nat.is_lt(x,y))

def from_group(group: Group, window: S.TrialWindow, mixed: Bool) -> Maybe<&2,Sample>:
  match group window:
    case Group{+session,+id,+run,+evidence,+start,+end,+run_start,run_end,status,gap,input} S.TrialWindow{from,until}:
      +actions = List.sort(~Action,~by_start,input)
      +anchor = first_long(actions)
      +end_window = Nat.add(anchor,300000n)
      +chosen = selected_actions(anchor,end_window,actions)
      sample_if(S.all([Bool.not(gap),String.eq(status,"completed"),Nat.is_gt(run_start,0n),
        Nat.is_le(run_start,start),Nat.is_le(start,anchor),Nat.is_le(end,run_end),
        Nat.is_ge(anchor,from),Nat.is_le(end_window,until),Nat.is_le(end_window,end),
        Nat.is_lt(List.length(&2,Action,actions),64n),
        Bool.not(String.is_empty(session)),Bool.not(String.is_empty(id)),
        Bool.not(String.is_empty(run)),Bool.not(String.is_empty(evidence)),
        eligible(chosen,mixed)]),Sample{session,id,run,evidence,anchor,chosen})

def by_anchor(a: Sample, b: Sample) -> Bool:
  match a b:
    case Sample{_,id,_,_,+x,_} Sample{_,other,_,_,+y,_}:
      Bool.pick(Bool,Nat.is_eq(x,y),String.is_lt(id,other),Nat.is_lt(x,y))

def add_sample(sample: Maybe<&2,Sample>, tail: List<&2,Sample>) -> List<&2,Sample>:
  match sample:
    case None{}: tail
    case Some{item}: item <> tail

def candidates(groups: List<&2,Group>, +window: S.TrialWindow, +mixed: Bool) -> List<&2,Sample>:
  match groups:
    case []: []
    case group <> rest: add_sample(from_group(group,window,mixed),candidates(rest,window,mixed))

def session(item: Sample) -> String:
  match item:
    case Sample{key,_,_,_,_,_}: key

def seen_sessions(samples: List<&2,Sample>, seen: Map<&2,Bool>) -> Map<&2,Bool>:
  match samples:
    case []: seen
    case sample <> rest: seen_sessions(rest,Map.set(&2,Bool,seen,session(sample),True{}))

def distinct(items: List<&2,Sample>, +seen: Map<&2,Bool>) -> List<&2,Sample>:
  match items:
    case []: []
    case +sample <> rest:
      +key = session(sample)
      +tail = distinct(rest,Map.set(&2,Bool,seen,key,True{}))
      Bool.pick(List<&2,Sample>,S.was_seen(Map.has(&2,Bool,seen,key)),tail,sample <> tail)

def doubled_counts(samples: List<&2,Sample>) -> List<&2,Nat>:
  match samples:
    case []: []
    case Sample{_,_,_,_,_,actions} <> rest:
      Nat.mul(2n,List.length(&2,Action,actions)) <> doubled_counts(rest)

def oldest(groups: List<&2,Group>, +old: Nat) -> Nat:
  match groups:
    case []: old
    case Group{_,_,_,_,start,_,_,_,_,_,_} <> rest: oldest(rest,Nat.min(old,start))

def cohort(window: S.TrialWindow, snapshot: Snapshot, mixed: Bool, excluded: Map<&2,Bool>) -> Cohort:
  match window snapshot:
    case S.TrialWindow{+from,+until} Snapshot{+cutoff,start,partial,+groups}:
      +capped = Bool.and(Nat.is_ge(List.length(&2,Group,groups),80n),Nat.is_le(from,oldest(groups,cutoff)))
      +samples = distinct(List.sort(~Sample,~by_anchor,candidates(groups,S.TrialWindow{from,until},mixed)),excluded)
      +count = List.length(&2,Sample,samples)
      Cohort{S.coverage(Nat.is_eq(cutoff,0n),Nat.is_lt(cutoff,until),
        Bool.or(partial,Bool.or(capped,Nat.is_gt(start,from))),False{}),cutoff,count,
        Trend.median(count,doubled_counts(samples)),samples}

def exclude(prospective: Bool, baseline: Cohort) -> Map<&2,Bool>:
  match prospective baseline:
    case True{} Cohort{_,_,_,_,samples}: seen_sessions(samples,Map.new(&2,Bool))
    case _ _: Map.new(&2,Bool)

def late(result: Cohort, prospective: Bool, registered: Nat) -> Bool:
  match result:
    case Cohort{_,cutoff,_,_,_}: Bool.and(prospective,Nat.is_gt(cutoff,registered))

def baseline_ready(base: Cohort, minimum: Nat) -> Bool:
  match base:
    case Cohort{"retained",_,count,_,_}: Nat.is_ge(count,minimum)
    case _: False{}

def decide(state: String, enough: Bool, b: Maybe<&2,Nat>, o: Maybe<&2,Nat>, ratio: Nat) -> String:
  match state:
    case "retained": Bool.pick(String,enough,S.compare(b,o,ratio),"insufficient_session_history")
    case "window_open": "pending"
    case "unavailable": "pending"
    case _: "insufficient_session_history"

def compare_cohorts(base: Cohort, out: Cohort, minimum: Nat, ratio: Nat) -> String:
  match base out:
    case Cohort{_,_,_,b,_} Cohort{state,_,count,o,_}:
      decide(state,Nat.is_ge(count,minimum),b,o,ratio)

def verdict(late: Bool, ready: Bool, base: Cohort, out: Cohort, minimum: Nat, ratio: Nat) -> String:
  match late ready:
    case True{} _: "baseline_after_registration"
    case _ False{}: "insufficient_session_history"
    case _ True{}: compare_cohorts(base,out,minimum,ratio)
