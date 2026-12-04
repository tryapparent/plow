import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W
import ../native/input.bend as In
import ../native/output.bend as Out
import ./session-cohort/main.bend as C
import ./score.bend as S
import ./trial-input.bend as Dec

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../native/stdin.c"

def action_evidence(+doc: W.Value, expected_tool: String) -> String:
  match expected_tool:
    case "": W.field(doc,"evidence_id")
    case tool: Bool.pick(String,String.eq(W.field(doc,"tool_name"),tool),W.field(doc,"evidence_id"),"")

def actions(rows: List<&2,W.Value>, +scoped_order: Bool, +expected_tool: String) -> List<&2,C.Action>:
  match rows:
    case []: []
    case +doc <> rest:
      +session = W.field(doc,"session_key")
      +id = W.field(doc,"action_span_id")
      +start = Dec.nat(doc,"start_ms")
      +end = Dec.nat(doc,"end_ms")
      C.Action{session,W.field(doc,"run_span_id"),id,action_evidence(doc,expected_tool),start,end,Nat.sub(end,start),
        Bool.pick(String,scoped_order,session,W.key(session,id)),id,W.NullValue{}} <> actions(rest,scoped_order,expected_tool)

def partial(value: W.Value) -> Bool:
  match value:
    case W.BoolValue{False{}}: False{}
    case _: True{}

def snapshot_fields(+pub: W.Value, rows: W.Value, scoped_order: Bool, expected_tool: String) -> C.Snapshot:
  match rows:
    case W.ArrayValue{items}:
      C.Snapshot{Dec.nat(pub,"window_start_ms"),Dec.nat(pub,"cutoff_ms"),partial(W.at(pub,"partial")),actions(items,scoped_order,expected_tool)}
    case _: C.Snapshot{0n,0n,True{},[]}

def snapshot(+doc: W.Value, scoped_order: Bool) -> C.Snapshot:
  snapshot_fields(W.at(doc,"publication"),W.at(doc,"actions"),scoped_order,"")

def wait_snapshot(+doc: W.Value) -> C.Snapshot:
  snapshot_fields(W.at(doc,"publication"),W.at(doc,"actions"),True{},"wait")

def forecast(+doc: W.Value) -> C.Forecast:
  C.Forecast{W.field(doc,"id"),Dec.nat(doc,"registrationMs"),Dec.nat(doc,"baselineCutoffMs"),
    Dec.nat(doc,"outcomeFromMs"),Dec.nat(doc,"outcomeToMs"),Dec.nat(doc,"maximumMedianMs"),Dec.nat(doc,"minSessions")}

def action_report(item: C.Action) -> V.Json:
  match item:
    case C.Action{session,run,id,evidence,start,end,elapsed,_,_,_}:
      J.obj([("sessionKey",J.str(session)),("runSpanId",J.str(run)),("actionSpanId",J.str(id)),
        ("evidenceId",J.str(evidence)),("startMs",Out.number(start)),("endMs",Out.number(end)),
        ("envelopeMs",Out.number(elapsed))])

def cohort_report(item: C.Cohort) -> V.Json:
  match item:
    case C.Cohort{coverage,cutoff,count,median,rows}:
      J.obj([("coverage",J.str(coverage)),("cutoffMs",Out.number(cutoff)),("sessionCount",Out.number(count)),
        ("medianTwiceMs",Out.optional(Nat,Out.number,median)),("sessions",Out.array(~C.Action,~action_report,rows))])

def result(item: C.Forecast, baseline: C.Snapshot, outcome: C.Snapshot) -> V.Json:
  match item:
    case C.Forecast{id,registered,+baseline_cutoff,+from,+until,+limit,+minimum}:
      +base = C.baseline_cohort(baseline,baseline_cutoff,81n)
      +later = C.cohort(outcome,from,until,81n,C.baseline_sessions(base))
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("mode",J.str("prospective")),
        ("scope",J.str("coding_agent_session")),("metric",J.str("standalone-git-status-tool-envelope-ms")),
        ("trialId",J.str(id)),("registeredMs",Out.number(registered)),("outcomeFromMs",Out.number(from)),
        ("outcomeToMs",Out.number(until)),("maximumMedianMs",Out.number(limit)),("minSessions",Out.number(minimum)),
        ("status",J.str(C.verdict(C.baseline_ready(base,baseline_cutoff,minimum),later,minimum,limit))),
        ("baseline",cohort_report(base)),("outcome",cohort_report(later))])

def evaluate(ok: Bool, item: C.Forecast, +doc: V.Json) -> IO(Unit):
  match ok:
    case True{}: IO.print(J.print(result(item,snapshot(In.wire(8n,J.get(doc,"baseline")),False{}),
      snapshot(In.wire(8n,J.get(doc,"outcome")),False{}))))
    case False{}: IO.die(Unit,1,"Invalid Git envelope forecast")

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{+doc}:
      +raw = In.wire(4n,J.get(doc,"trial"))
      +item = forecast(raw)
      evaluate(S.all([C.valid(item),String.eq(W.field(raw,"metric"),"standalone-git-status-tool-envelope-ms"),
        String.eq(W.field(raw,"estimator"),"median")]),item,doc)
    case None{}: IO.die(Unit,1,"Expected a JSON Git envelope scorecard request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
