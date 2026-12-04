import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/output.bend as Out
import ../session-cohort/main.bend as C
import ../score.bend as S
import ../trial-input.bend as Dec

type Measurement is Data:
  Measurement{cursor: Nat, total: Nat, valid: Bool, intervals: List<&2,W.Value>}

def waits(label: String) -> Bool:
  match label:
    case "process_wait": True{}
    case "wait_group": True{}
    case _: False{}

def measured(+doc: W.Value, item: Measurement) -> Measurement:
  match item:
    case Measurement{cursor,total,valid,+intervals}:
      +start = Dec.nat(doc,"startMs")
      +end = Dec.nat(doc,"endMs")
      +label = W.field(doc,"classification")
      +is_wait = waits(label)
      +complete = S.all([valid,W.named(label),Nat.is_eq(start,cursor),Nat.is_lt(start,end)])
      Measurement{end,Nat.add(total,Bool.pick(Nat,is_wait,Nat.sub(end,start),0n)),complete,
        Bool.pick(List<&2,W.Value>,is_wait,doc <> intervals,intervals)}

def segments(rows: List<&2,W.Value>, state: Measurement) -> Measurement:
  match rows:
    case []: state
    case row <> rest: segments(rest,measured(row,state))

def block(value: W.Value, state: Measurement) -> Measurement:
  match value:
    case W.ArrayValue{items}: segments(items,state)
    case _: Measurement{0n,0n,False{},[]}

def blocks(rows: List<&2,W.Value>, state: Measurement) -> Measurement:
  match rows:
    case []: state
    case row <> rest: blocks(rest,block(W.at(row,"segments"),state))

def apply_measurement(item: C.Action, amount: Measurement) -> C.Action:
  match item amount:
    case C.Action{session,run,id,evidence,start,+end,_,order_scope,order_id,_} Measurement{cursor,total,valid,rows}:
      +complete = Bool.and(valid,Nat.is_eq(cursor,end))
      C.Action{session,run,id,Bool.pick(String,complete,evidence,""),start,end,total,order_scope,order_id,
        W.ArrayValue{List.reverse(&2,W.Value,rows)}}

def action(+item: C.Action, value: W.Value) -> C.Action:
  match item:
    case C.Action{_,_,_,_,start,_,_,_,_,_}:
      apply_measurement(item,blocks(W.rows(value),Measurement{start,0n,True{},[]}))

def interval_report(+doc: W.Value) -> V.Json:
  J.obj([("startMs",Out.number(Dec.nat(doc,"startMs"))),("endMs",Out.number(Dec.nat(doc,"endMs"))),
    ("classification",J.str(W.field(doc,"classification")))])

def report(item: C.Action) -> V.Json:
  match item:
    case C.Action{session,run,_,_,+start,+end,wait,_,_,source}:
      J.obj([("sessionKey",J.str(session)),("runSpanId",J.str(run)),("source",J.str("t3_history")),
        ("startMs",Out.number(start)),("endMs",Out.number(end)),("elapsedMs",Out.number(Nat.sub(end,start))),
        ("observedWaitMs",Out.number(wait)),("waitIntervals",Out.array(~W.Value,~(doc => interval_report(doc)),W.rows(source)))])
