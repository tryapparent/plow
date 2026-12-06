import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../activity-input.bend as Input

type Claim is Data:
  Absent{}
  Witness{at: Nat, startedSecond: Nat, phase: String, evidence: String}
  Conflict{}

type Turn is Data:
  Turn{thread: String, session: String, id: String, start: Claim, terminal: Claim, activeThrough: Nat}

type Projection is Data:
  Projection{runs: List<&2,S.Evidence>, partial: Bool}

def physical_phase(+status: String) -> String:
  Bool.pick(String,String.eq(status,"failed"),"completed",status)

def richer_outcome(prior: String, +next: String) -> String:
  Bool.pick(String,String.eq(prior,"failed"),"failed",next)

def reconcile(prior: Claim, +next: Claim) -> Claim:
  match prior next:
    case Absent{} next: next
    case Witness{at,+second,+phase,evidence} Witness{+other,+other_second,+other_phase,+other_evidence}:
      +seconds_agree = Bool.or(Nat.is_eq(second,other_second),Bool.or(Nat.is_eq(second,0n),Nat.is_eq(other_second,0n)))
      +same_event = Bool.and(Nat.is_eq(at,other),String.eq(evidence,other_evidence))
      +same_phase = String.eq(physical_phase(phase),physical_phase(other_phase))
      +same = Bool.and(same_event,Bool.and(seconds_agree,same_phase))
      Bool.pick(Claim,same,Witness{other,Nat.max(second,other_second),richer_outcome(phase,other_phase),other_evidence},Conflict{})
    case _ _: Conflict{}

def update(found: Map<&2,Turn> & Turn, key: String, starting: Bool, claim: Claim) -> Map<&2,Turn>:
  match found starting:
    case (table,Turn{thread,session,id,start,ending,through}) True{}:
      Map.set(&2,Turn,table,key,Turn{thread,session,id,reconcile(start,claim),ending,through})
    case (table,Turn{thread,session,id,start,ending,through}) False{}:
      Map.set(&2,Turn,table,key,Turn{thread,session,id,start,reconcile(ending,claim),through})

def store(+row: W.Value, +at: Nat, +cutoff: Nat, +table: Map<&2,Turn>) -> Map<&2,Turn>:
  +scope = W.field(row,"scope")
  +session = W.field(row,"sessionId")
  +thread = String.concat(["codex:",scope,":",session])
  +id = W.field(row,"turnId")
  +root = W.field(row,"rootTurnId")
  +phase = W.field(row,"phase")
  +starting = String.eq(phase,"started")
  +terminal = Bool.or(String.eq(phase,"completed"),String.eq(phase,"interrupted"))
  +identity = Bool.and(W.named(scope),Bool.and(W.named(session),Bool.and(W.named(id),String.eq(thread,W.field(row,"threadKey")))))
  +owned = Bool.and(identity,Bool.or(String.is_empty(root),String.eq(root,id)))
  +seen = Bool.and(Nat.is_gt(at,0n),Nat.is_le(at,cutoff))
  +accepted = Bool.and(owned,Bool.and(seen,Bool.or(starting,terminal)))
  +second = Input.clock(row,"startedSeconds")
  +boundary = Bool.pick(Nat,starting,second,Input.clock(row,"completedSeconds"))
  +consistent = Bool.or(Nat.is_eq(boundary,0n),Nat.is_eq(Nat.div(at,1000n),boundary))
  +evidence = W.field(row,"eventId")
  +failure = Bool.and(String.eq(phase,"completed"),W.flag(row,"failed"))
  +status = Bool.pick(String,failure,"failed",phase)
  +claim = Bool.pick(Claim,Bool.and(consistent,W.named(evidence)),Witness{at,second,status,evidence},Conflict{})
  +key = W.key(thread,id)
  empty : Turn = Turn{thread,session,id,Absent{},Absent{},0n}
  Bool.pick(Map<&2,Turn>,accepted,update(Map.get(Turn,empty,table,key),key,starting,claim),table)

def witness(found: Map<&2,Turn> & Turn, key: String, at: Nat) -> Map<&2,Turn>:
  match found:
    case (table,Turn{thread,session,id,start,terminal,prior}):
      Map.set(&2,Turn,table,key,Turn{thread,session,id,start,terminal,Nat.max(prior,at)})

# A bounded App Server sample can corroborate an open root turn. Only rollout
# evidence owns its start and terminal clocks. A waiting sample gives no execution credit.
def store_active(+row: W.Value, cutoff: Nat, +table: Map<&2,Turn>) -> Map<&2,Turn>:
  +scope = W.field(row,"scope")
  +session = W.field(row,"sessionId")
  +thread = String.concat(["codex:",scope,":",session])
  +id = W.field(row,"activeTurnId")
  +observed = Input.clock(row,"observedMs")
  +through = Input.clock(row,"turnObservedMs")
  +identity = Bool.and(W.named(scope),Bool.and(W.named(session),Bool.and(W.named(id),String.eq(thread,W.field(row,"threadKey")))))
  +clocked = Bool.and(Nat.is_gt(observed,0n),Bool.and(Nat.is_eq(observed,Input.clock(row,"timestampMs")),
    Bool.and(Nat.is_le(observed,through),Nat.is_le(through,cutoff))))
  +valid = Bool.and(identity,Bool.and(clocked,Bool.and(String.eq(W.field(row,"status"),"running"),
    Nat.is_eq(Input.clock(row,"schemaVersion"),2n))))
  +key = W.key(thread,id)
  empty : Turn = Turn{thread,session,id,Absent{},Absent{},0n}
  Bool.pick(Map<&2,Turn>,valid,witness(Map.get(Turn,empty,table,key),key,through),table)

def ingest(source: String, kind: String, +row: W.Value, cutoff: Nat, table: Map<&2,Turn>) -> Map<&2,Turn>:
  match source kind:
    case "codex_history" "codex_turn": store(row,Input.clock(row,"timestampMs"),cutoff,table)
    case "codex_thread_observation" "codex_thread_observation": store_active(row,cutoff,table)
    case _ _: table

def index(rows: List<&2,W.InputRow>, +cutoff: Nat, table: Map<&2,Turn>) -> Map<&2,Turn>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      +row = W.at(envelope,"record")
      index(rest,cutoff,ingest(Input.source(envelope),W.field(row,"kind"),row,cutoff,table))

def run(thread: String, session: String, id: String, evidence: String, status: String, +stamp: Nat, seen: Nat, +start: Nat, end: Nat) -> S.Evidence:
  S.Evidence{"codex_history","run",evidence,thread,id,session,"",status,stamp,seen,stamp,start,start,end,
    "","","","","",S.no_tool_evidence()}

def finish(compatible: Bool, thread: String, session: String, id: String, evidence: String, phase: String, +start: Nat, +end: Nat,
    out: Projection) -> Projection:
  match compatible out:
    case True{} Projection{runs,partial}: Projection{run(thread,session,id,evidence,phase,end,end,start,end) <> runs,partial}
    case False{} Projection{runs,_}: Projection{run(thread,session,id,evidence,"running",start,start,start,0n) <> runs,True{}}

def project(turn: Turn, out: Projection) -> Projection:
  match turn out:
    case Turn{thread,session,id,Witness{+start,_,_,evidence},Absent{},through} Projection{runs,partial}:
      Projection{run(thread,session,id,evidence,"running",start,Nat.max(start,through),start,0n) <> runs,partial}
    case Turn{thread,session,id,Witness{+start,_,_,evidence},Conflict{},_} Projection{runs,_}:
      Projection{run(thread,session,id,evidence,"running",start,start,start,0n) <> runs,True{}}
    case Turn{thread,session,id,Witness{+start,_,_,evidence},Witness{+end,+second,phase,_},_} out:
      +agrees = Bool.or(Nat.is_eq(second,0n),Nat.is_eq(second,Nat.div(start,1000n)))
      finish(Bool.and(agrees,Nat.is_lt(start,end)),thread,session,id,evidence,phase,start,end,out)
    case Turn{_,_,_,Absent{},Absent{},_} out: out
    case _ Projection{runs,_}: Projection{runs,True{}}

def retain(legacy: Set & Bool, turn: Turn, state: Projection) -> Projection:
  match legacy:
    case (_,True{}): state
    case (_,False{}): project(turn,state)

def collect(rows: List<&2,Turn>, +legacy: Set, state: Projection) -> Projection:
  match rows:
    case []: state
    case +turn <> rest:
      match turn:
        case Turn{_,session,_,_,_,_}: collect(rest,legacy,retain(Set.has(legacy,session),turn,state))

def finish_index(turns: Map<&2,Turn>, legacy: Set) -> Projection:
  collect(Map.values(&2,Turn,turns),legacy,Projection{[],False{}})

def read(rows: List<&2,W.InputRow>, cutoff: Nat) -> Projection:
  finish_index(index(rows,cutoff,Map.new(&2,Turn)),Set.new())
