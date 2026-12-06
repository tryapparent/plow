import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../activity-input.bend as I
import ./native-runs.bend as Native

type Submission is Data:
  Missing{}
  Item{turn: String, item: String, event: String, submitted: Nat, observed: Nat}
  Ambiguous{}

type Recovery is Data:
  Recovery{status: String, turnId: Maybe<&2,String>, submissionEventId: Maybe<&2,String>, submittedMs: Maybe<&2,Nat>,
    terminalEventId: Maybe<&2,String>, finishedMs: Maybe<&2,Nat>}

def same(+a: Submission, +b: Submission) -> Submission:
  match a b:
    case Missing{} b: b
    case Item{turn,item,event,at,seen} Item{+other,+other_item,+other_event,+when,+observed}:
      +identity = Bool.and(String.eq(turn,other),Bool.and(String.eq(item,other_item),String.eq(event,other_event)))
      +clocks = Bool.and(Nat.is_eq(at,when),Nat.is_eq(seen,observed))
      Bool.pick(Submission,Bool.and(identity,clocks),Item{other,other_item,other_event,when,observed},Ambiguous{})
    case _ _: Ambiguous{}

def include(+row: W.Value, +scope: String, +session: String, batch: String, +from: Nat, cutoff: Nat,
    +previous: Submission) -> Submission:
  +kind = String.eq(W.field(row,"kind"),"codex_merge_submission")
  +key = String.concat(["codex:",scope,":",session])
  +owner = Bool.and(String.eq(key,W.field(row,"threadKey")),Bool.and(String.eq(scope,W.field(row,"scope")),
    String.eq(session,W.field(row,"sessionId"))))
  +turn = W.field(row,"turnId")
  +item = W.field(row,"itemId")
  +event = W.field(row,"eventId")
  +batch_match = String.eq(batch,W.field(row,"batchId"))
  +observed = I.clock(row,"timestampMs")
  +at = I.clock(row,"submittedMs")
  +within = Bool.and(Nat.is_gt(at,0n),Bool.and(Nat.is_le(from,at),Bool.and(Nat.is_le(at,observed),Nat.is_le(observed,cutoff))))
  +identity = Bool.and(W.named(turn),Bool.and(W.named(item),W.named(event)))
  +eligible = Bool.and(kind,Bool.and(owner,Bool.and(batch_match,Bool.and(within,identity))))
  Bool.pick(Submission,eligible,same(previous,Item{turn,item,event,at,observed}),previous)

def scan(rows: List<&2,W.InputRow>, +scope: String, +session: String, +batch: String, +from: Nat, +cutoff: Nat,
    +out: Submission) -> Submission:
  match rows:
    case []: out
    case W.InputRow{_,+envelope} <> rest:
      +trust = Bool.and(String.eq(I.source(envelope),"codex_history"),Nat.is_eq(I.version(envelope),1n))
      scan(rest,scope,session,batch,from,cutoff,Bool.pick(Submission,trust,
        include(W.at(envelope,"record"),scope,session,batch,from,cutoff,out),out))

def unloaded(status: String) -> Recovery:
  Recovery{status,None{},None{},None{},None{},None{}}

def admitted_bound(+turn: String, +item: String, +at: Nat, end_event: String, end: Nat, +status: String,
    +valid: Bool) -> Recovery:
  Recovery{Bool.pick(String,valid,status,"admitted"),Some{turn},Some{item},Some{at},
    Bool.pick(Maybe<&2,String>,valid,Some{end_event},None{}),Bool.pick(Maybe<&2,Nat>,valid,Some{end},None{})}

def result(projection: Native.Projection, terminal: Native.Claim, +turn: String, item: String, +at: Nat) -> Recovery:
  match projection terminal:
    case Native.Projection{S.Evidence{_,_,_,_,_,_,_,status,_,_,_,_,start,+end,_,_,_,_,_,_} <> [],False{}}
         Native.Witness{_,_,_,event}:
      +inside = Bool.and(Nat.is_le(start,at),Bool.and(Nat.is_gt(end,0n),Nat.is_le(at,end)))
      admitted_bound(turn,item,at,event,end,status,inside)
    case _ _: Recovery{"admitted",Some{turn},Some{item},Some{at},None{},None{}}

def turn_result(found: Map<&2,Native.Turn> & Native.Turn, turn_id: String, event: String, at: Nat) -> Recovery:
  match found:
    case (_, +turn):
      match turn:
        case Native.Turn{_,_,_,_,terminal,_}: result(Native.project(turn,Native.Projection{[],False{}}),terminal,turn_id,event,at)

def resolve(submission: Submission, scope: String, +session: String, cutoff: Nat, rows: List<&2,W.InputRow>) -> Recovery:
  match submission:
    case Missing{}: unloaded("missing")
    case Ambiguous{}: unloaded("ambiguous")
    case Item{+turn,_,event,at,_}:
      +thread = String.concat(["codex:",scope,":",session])
      +table = Native.index(rows,cutoff,Map.new(&2,Native.Turn))
      empty : Native.Turn = Native.Turn{thread,session,turn,Native.Absent{},Native.Absent{},0n}
      turn_result(Map.get(Native.Turn,empty,table,W.key(thread,turn)),turn,event,at)

def recover(+scope: String, +session: String, batch: String, from: Nat, +cutoff: Nat, partial: Bool,
    +rows: List<&2,W.InputRow>) -> Recovery:
  match partial:
    case True{}: unloaded("unavailable")
    case False{}: resolve(scan(rows,scope,session,batch,from,cutoff,Missing{}),scope,session,cutoff,rows)
