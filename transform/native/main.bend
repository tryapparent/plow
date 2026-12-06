import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W
import ../overview/activity-input.bend as Clocks
import ./input.bend as I
import ./trace-input.bend as TI
import ./trace-output.bend as TO
import ./worker/main.bend as Worker

# The standalone command retains its detailed native trace mode. Platform
# serves the same workload through the existing streaming trace artifact.
def trace(valid: Bool, doc: W.Value, rows: V.Json) -> IO(Unit):
  match valid:
    case False{}: IO.die(Unit,1,"Expected a bounded thread evidence window")
    case True{}: Worker.report(TO.publication(TI.run(doc,rows)))

def dispatch(mode: String, +doc: W.Value, items: V.Json, ci: V.Json, usage: V.Json) -> IO(Unit):
  match mode:
    case "transform-thread-traces":
      trace(Nat.is_lt(Clocks.clock(doc,"windowStartMs"),Clocks.clock(doc,"cutoffMs")),doc,items)
    case mode: Worker.dispatch(mode,doc,items,ci,usage)

def request(evidence: V.Json, doc: W.Value, ci: V.Json, usage: V.Json) -> IO(Unit):
  match evidence doc:
    case V.JArr{items} +doc: dispatch(W.field(doc,"mode"),doc,items,ci,usage)
    case _ _: IO.die(Unit,1,"Expected an evidence array")

def run(parsed: Maybe<&2,V.Json>) -> IO(Unit):
  match parsed:
    case Some{+doc}: request(J.get(doc,"evidence"),I.metadata(doc),J.get(doc,"ciEvidence"),J.get(doc,"usageEvidence"))
    case None{}: IO.die(Unit,1,"Invalid JSON request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- Worker.read_stdin()
    input : String <- IO.pass(String,read)
    run(J.parse(input))
