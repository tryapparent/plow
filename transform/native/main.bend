import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W
import ../runtime/transform-v1.bend as Ranking
import ../overview/overview-v1.bend as Overview
import ./input.bend as I
import ./ranking-output.bend as R
import ./overview-output.bend as O
import ../overview/pr-cycle-time.bend as Cycle
import ./cycle-output.bend as C
import ./trace-input.bend as TI
import ./trace-output.bend as TO
import ../overview/activity-input.bend as Clocks
import ../spend/report.bend as Spend
import ../spend/wire.bend as SpendWire
import ./spend-output.bend as S

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "./stdin.c"

def report(value: V.Json) -> IO(Unit):
  match value:
    case V.JNull{}: IO.die(Unit,1,"Invalid Transform cutoff")
    case _: IO.print(J.print(value))

def trace(valid: Bool, doc: W.Value, rows: V.Json) -> IO(Unit):
  match valid:
    case False{}: IO.die(Unit,1,"Expected a bounded thread evidence window")
    case True{}: report(TO.publication(TI.run(doc,rows)))

def spend(valid: Bool, from: Nat, cutoff: Nat, partial: Bool, items: List<&2,W.InputRow>) -> IO(Unit):
  match valid:
    case False{}: IO.die(Unit,1,"Expected a bounded spend evidence window")
    case True{}: report(S.report(Spend.report(from,cutoff,partial,items)))

def spend_request(+doc: W.Value, items: List<&2,W.InputRow>) -> IO(Unit):
  +from = Clocks.clock(doc,"windowStartMs")
  +cutoff = Clocks.clock(doc,"cutoffMs")
  spend(Bool.and(Nat.is_lt(from,cutoff),Nat.is_le(Nat.sub(cutoff,from),604800000n)),from,cutoff,W.flag(doc,"partial"),items)

def dispatch(mode: String, +doc: W.Value, items: V.Json) -> IO(Unit):
  match mode:
    case "transform-v1":
      report(R.report(Ranking.transform_v1(Nat.show(Clocks.clock(doc,"cutoffMs")),W.flag(doc,"partial"),
        I.rows(True{},J.items(V.JArr{items})))))
    case "transform-overview-v1":
      report(O.report(Overview.overview_v1(Nat.show(Clocks.clock(doc,"cutoffMs")),W.flag(doc,"partial"),
        I.rows(False{},J.items(V.JArr{items})))))
    case "transform-pr-cycle-time-v1":
      report(C.report(Cycle.cycle_time(Clocks.clock(doc,"windowStartMs"),Clocks.clock(doc,"cutoffMs"),
        W.flag(doc,"partial"),I.rows(False{},J.items(V.JArr{items})))))
    case "transform-thread-traces":
      trace(Nat.is_lt(Clocks.clock(doc,"windowStartMs"),Clocks.clock(doc,"cutoffMs")),doc,items)
    case "transform-spend-v1":
      spend_request(doc,I.rows(False{},J.items(V.JArr{items})))
    case "transform-spend-v2":
      spend_request(doc,SpendWire.rows(I.rows(False{},J.items(V.JArr{items}))))
    case _: IO.die(Unit,1,"Expected a Transform mode")

def request(evidence: V.Json, doc: W.Value) -> IO(Unit):
  match evidence doc:
    case V.JArr{items} +doc: dispatch(W.field(doc,"mode"),doc,items)
    case _ _: IO.die(Unit,1,"Expected an evidence array")

def run(parsed: Maybe<&2,V.Json>) -> IO(Unit):
  match parsed:
    case Some{+doc}: request(J.get(doc,"evidence"),I.metadata(doc))
    case None{}: IO.die(Unit,1,"Invalid JSON request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    run(J.parse(input))
