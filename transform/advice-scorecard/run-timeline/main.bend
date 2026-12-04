import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/input.bend as In
import ../../native/output.bend as Out
import ../session-cohort/main.bend as C
import ../score.bend as S
import ../trial-input.bend as Dec
import ./wait.bend as Wait

type Trial is Data:
  Trial{forecast: C.Forecast, baseline_from: Nat}

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../../native/stdin.c"

def trial(+doc: W.Value) -> Trial:
  Trial{C.Forecast{W.field(doc,"id"),Dec.nat(doc,"registrationMs"),Dec.nat(doc,"baselineCutoffMs"),
    Dec.nat(doc,"outcomeFromMs"),Dec.nat(doc,"outcomeToMs"),Dec.nat(doc,"maximumMedianMs"),Dec.nat(doc,"minSessions")},
    Dec.nat(doc,"baselineFromMs")}

def baseline_valid(from: Nat, item: C.Forecast) -> Bool:
  match item:
    case C.Forecast{_,_,cutoff,_,_,_,_}: Nat.is_lt(from,cutoff)

def valid(item: Trial) -> Bool:
  match item:
    case Trial{+forecast,from}: Bool.and(C.valid(forecast),baseline_valid(from,forecast))

def partial(value: W.Value) -> Bool:
  match value:
    case W.BoolValue{False{}}: False{}
    case _: True{}

def measured(wait: Bool, item: C.Action, blocks: W.Value) -> C.Action:
  match wait:
    case True{}: Wait.action(item,blocks)
    case False{}: item

def runs(rows: List<&2,W.Value>, +floor: Nat, +cutoff: Nat, +wait: Bool) -> List<&2,C.Action>:
  match rows:
    case []: []
    case +doc <> rest:
      +start = Dec.nat(doc,"start_ms")
      +end = Dec.nat(doc,"end_ms")
      +session = W.field(doc,"session_key")
      +run = W.field(doc,"run_span_id")
      +eligible = S.all([String.eq(W.field(doc,"status"),"completed"),
        Nat.is_lt(floor,start),Nat.is_lt(start,end),Nat.is_lt(end,cutoff)])
      measured(wait,C.Action{session,run,run,Bool.pick(String,eligible,run,""),start,end,Nat.sub(end,start),
        session,run,W.NullValue{}},W.at(doc,"blocks")) <> runs(rest,floor,cutoff,wait)

def snapshot_fields(+pub: W.Value, rows: W.Value, wait: Bool) -> C.Snapshot:
  match rows:
    case W.ArrayValue{items}:
      +start = Dec.nat(pub,"window_start_ms")
      +cutoff = Dec.nat(pub,"cutoff_ms")
      C.Snapshot{start,cutoff,partial(W.at(pub,"partial")),runs(items,start,cutoff,wait)}
    case _: C.Snapshot{0n,0n,True{},[]}

def snapshot(+doc: W.Value) -> C.Snapshot:
  snapshot_fields(W.at(doc,"publication"),W.at(doc,"runs"),False{})

def metric_snapshot(+doc: W.Value, wait: Bool) -> C.Snapshot:
  snapshot_fields(W.at(doc,"publication"),W.at(doc,"runs"),wait)

def run_report(item: C.Action) -> V.Json:
  match item:
    case C.Action{session,run,_,_,start,end,elapsed,_,_,_}:
      J.obj([("sessionKey",J.str(session)),("runSpanId",J.str(run)),("source",J.str("t3_history")),
        ("startMs",Out.number(start)),("endMs",Out.number(end)),("elapsedMs",Out.number(elapsed))])

def report_actions(wait: Bool, rows: List<&2,C.Action>) -> V.Json:
  match wait:
    case True{}: Out.array(~C.Action,~Wait.report,rows)
    case False{}: Out.array(~C.Action,~run_report,rows)

def cohort_report(item: C.Cohort, +wait: Bool) -> V.Json:
  match item:
    case C.Cohort{coverage,cutoff,count,median,rows}:
      J.obj([("coverage",J.str(coverage)),("cutoffMs",Out.number(cutoff)),("sessionCount",Out.number(count)),
        ("medianTwiceMs",Out.optional(Nat,Out.number,median)),
        ("sessions",report_actions(wait,rows))])

def result(item: Trial, baseline: C.Snapshot, outcome: C.Snapshot, metric: String, +wait: Bool) -> V.Json:
  match item:
    case Trial{C.Forecast{id,registered,+baseline_cutoff,+from,+until,+limit,+minimum},baseline_from}:
      +base = C.cohort_for(baseline,"run:",baseline_from,baseline_cutoff,161n,Map.new(&2,Bool))
      +later = C.cohort_for(outcome,"run:",from,until,161n,C.baseline_sessions(base))
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("mode",J.str("prospective")),
        ("scope",J.str("coding_agent_session")),("metric",J.str(metric)),
        ("trialId",J.str(id)),("registeredMs",Out.number(registered)),("outcomeFromMs",Out.number(from)),
        ("outcomeToMs",Out.number(until)),("maximumMedianMs",Out.number(limit)),("minSessions",Out.number(minimum)),
        ("status",J.str(C.verdict(C.baseline_ready(base,baseline_cutoff,minimum),later,minimum,limit))),
        ("baseline",cohort_report(base,wait)),("outcome",cohort_report(later,wait))])

def evaluate(ok: Bool, item: Trial, +doc: V.Json, metric: String, +wait: Bool) -> IO(Unit):
  match ok:
    case True{}: IO.print(J.print(result(item,metric_snapshot(In.wire(10n,J.get(doc,"baseline")),wait),
      metric_snapshot(In.wire(10n,J.get(doc,"outcome")),wait),metric,wait)))
    case False{}: IO.die(Unit,1,"Invalid completed agent run forecast")

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{+doc}:
      +raw = In.wire(4n,J.get(doc,"trial"))
      +item = trial(raw)
      +metric = W.field(raw,"metric")
      +wait = String.eq(metric,"first-completed-agent-run-observed-wait-ms")
      +supported = Bool.or(String.eq(metric,"first-completed-agent-run-elapsed-ms"),wait)
      evaluate(S.all([valid(item),supported,String.eq(W.field(raw,"estimator"),"median")]),item,doc,metric,wait)
    case None{}: IO.die(Unit,1,"Expected a JSON completed agent run scorecard request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
