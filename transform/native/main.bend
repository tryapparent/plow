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
import ../overview/delivery-spend.bend as CycleSpend
import ./cycle-output.bend as C
import ./trace-input.bend as TI
import ./trace-output.bend as TO
import ../overview/activity-input.bend as Clocks
import ../spend/report.bend as Spend
import ../spend/report/claims.bend as Claims
import ../spend/report/provider-usage.bend as Provider
import ../spend/wire.bend as SpendWire
import ../spend/ci-retries.bend as Retries
import ../spend/retries/retry-investigation.bend as Investigation
import ../spend/retries/retry-summary.bend as RetrySummary
import ../spend/retries/opportunities.bend as Opportunities
import ./spend-output.bend as S
import ../spend/retries/child-evidence.bend as Children
import ./output.bend as Out
import ../overview/operation-spend/comparison.bend as OperationSpend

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

def retries(+from: Nat, +cutoff: Nat, partial: Bool, evidence: W.Value) -> Maybe<&2,Retries.Report>:
  match evidence:
    case W.ArrayValue{items}: Some{Retries.evaluate(from,cutoff,partial,items)}
    case _: None{}

def investigation(result: Investigation.Analysis, ci: Retries.Report, ci_partial: Bool, target_partial: Bool,
    clocks: Map<&2,Claims.Slot>) -> IO(Unit):
  match result:
    case Investigation.Analysis{receipt_report,+links,runs,+ambiguous}:
      +summary = RetrySummary.summarize(links,ambiguous)
      report(S.report(receipt_report,clocks,Some{ci},Some{S.InvestigationReport{ci_partial,target_partial,summary,links,
        Opportunities.evaluate(runs,summary,links,ambiguous)}}))

def spend_evidence(lookup: Bool, +from: Nat, +cutoff: Nat, partial: Bool, +items: List<&2,W.InputRow>,
    +ci_partial: Bool, target_partial: Bool, evidence: W.Value) -> IO(Unit):
  match lookup evidence:
    case True{} W.ArrayValue{+rows}:
      +clocks = Provider.index(items,Map.new(&2,Claims.Slot))
      investigation(Investigation.analyze(from,cutoff,partial,items,rows,clocks),Retries.evaluate(from,cutoff,ci_partial,rows),ci_partial,target_partial,clocks)
    case _ evidence:
      +clocks = Provider.index(items,Map.new(&2,Claims.Slot))
      report(S.report(Spend.report_with_provider(from,cutoff,partial,items,clocks),clocks,retries(from,cutoff,ci_partial,evidence),None{}))

def spend(valid: Bool, lookup: Bool, from: Nat, cutoff: Nat, partial: Bool, items: List<&2,W.InputRow>,
    ci_partial: Bool, target_partial: Bool, evidence: V.Json) -> IO(Unit):
  match valid:
    case False{}: IO.die(Unit,1,"Expected a bounded spend evidence window")
    case True{}: spend_evidence(lookup,from,cutoff,partial,items,ci_partial,target_partial,I.wire(12n,evidence))

def spend_request(+doc: W.Value, items: List<&2,W.InputRow>, evidence: V.Json) -> IO(Unit):
  +from = Clocks.clock(doc,"windowStartMs")
  +cutoff = Clocks.clock(doc,"cutoffMs")
  spend(Bool.and(Nat.is_lt(from,cutoff),Nat.is_le(Nat.sub(cutoff,from),604800000n)),W.flag(doc,"retryInvestigationEvidence"),
    from,cutoff,W.flag(doc,"partial"),items,W.flag(doc,"ciRetriesPartial"),W.flag(doc,"retryTargetPartial"),evidence)

def cycle_spend(usage: V.Json, +doc: W.Value) -> CycleSpend.Input:
  match usage:
    case V.JArr{items}:
      CycleSpend.input(W.clock(doc,"usageWindowStartMs"),W.flag(doc,"usagePartial"),I.rows(False{},J.items(V.JArr{items})))
    case _: CycleSpend.NoUsage{}

def dispatch(mode: String, +doc: W.Value, items: V.Json, ci: V.Json, usage: V.Json) -> IO(Unit):
  match mode:
    case "transform-v1":
      report(R.report(Ranking.transform_v1(Nat.show(Clocks.clock(doc,"cutoffMs")),W.flag(doc,"partial"),
        I.rows(True{},J.items(V.JArr{items})))))
    case "transform-overview-v1":
      report(O.report(Overview.overview_v1(Nat.show(Clocks.clock(doc,"cutoffMs")),W.flag(doc,"partial"),
        I.rows(False{},J.items(V.JArr{items})))))
    case "transform-pr-cycle-time-v1":
      report(C.report(Cycle.cycle_time_with_spend(Clocks.clock(doc,"windowStartMs"),Clocks.clock(doc,"cutoffMs"),
        W.flag(doc,"partial"),W.clock(doc,"t3WindowStartMs"),W.flag(doc,"t3Partial"),I.rows(False{},J.items(V.JArr{items})),
        cycle_spend(usage,doc))))
    case "transform-thread-traces":
      trace(Nat.is_lt(Clocks.clock(doc,"windowStartMs"),Clocks.clock(doc,"cutoffMs")),doc,items)
    case "transform-spend-v1":
      spend_request(doc,I.rows(False{},J.items(V.JArr{items})),ci)
    case "transform-spend-v2":
      spend_request(doc,SpendWire.rows(I.rows(False{},J.items(V.JArr{items}))),ci)
    case "transform-operation-spend":
      report(OperationSpend.evaluate(doc,items))
    case "transform-spend-child-evidence":
      report(Out.array(~V.Json,~Children.identity_json,
        Children.report(J.items(ci),J.items(V.JArr{items}),W.flag(doc,"partial"))))
    case _: IO.die(Unit,1,"Expected a Transform mode")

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
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    run(J.parse(input))
