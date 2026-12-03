import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W
import ../native/input.bend as In
import ../native/output.bend as Out
import ./score.bend as S
import ./session-samples.bend as Polls
import ./trial-input.bend as Dec

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../native/stdin.c"

def actions(rows: List<&2,W.Value>) -> List<&2,Polls.Action>:
  match rows:
    case []: []
    case +doc <> rest:
      Polls.Action{W.field(doc,"id"),W.field(doc,"evidence_id"),W.field(doc,"tool_name"),
        Dec.nat(doc,"start_ms"),Dec.nat(doc,"end_ms")} <> actions(rest)

def has_codex_gap(rows: List<&2,W.Value>) -> Bool:
  match rows:
    case []: False{}
    case doc <> rest: Bool.or(String.starts_with(W.field(doc,"reason"),"codex_"),has_codex_gap(rest))

def codex_gap(value: W.Value) -> Bool:
  match value:
    case W.ArrayValue{rows}: has_codex_gap(rows)
    case _: True{}

def groups(rows: List<&2,W.Value>) -> List<&2,Polls.Group>:
  match rows:
    case []: []
    case +doc <> rest:
      Polls.Group{W.field(doc,"thread_key"),W.field(doc,"id"),W.field(doc,"parent"),W.field(doc,"evidence_id"),
        Dec.nat(doc,"start_ms"),Dec.nat(doc,"end_ms"),Dec.nat(doc,"run_start_ms"),Dec.nat(doc,"run_end_ms"),W.field(doc,"run_status"),
        codex_gap(W.at(doc,"timing_gaps")),actions(W.rows(W.at(doc,"actions")))} <> groups(rest)

def partial(value: W.Value) -> Bool:
  match value:
    case W.BoolValue{False{}}: False{}
    case _: True{}

def snapshot_rows(+pub: W.Value, rows: W.Value) -> Polls.Snapshot:
  match rows:
    case W.ArrayValue{items}:
      +start = Dec.nat(pub,"window_start_ms")
      Polls.Snapshot{Dec.nat(pub,"cutoff_ms"),start,Bool.or(Nat.is_eq(start,0n),partial(W.at(pub,"partial"))),groups(items)}
    case _: Polls.Snapshot{0n,0n,True{},[]}

def snapshot(+doc: W.Value) -> Polls.Snapshot:
  snapshot_rows(W.at(doc,"publication"),W.at(doc,"observations"))

def action_report(action: Polls.Action) -> V.Json:
  match action:
    case Polls.Action{id,evidence,tool,start,end}:
      J.obj([("spanId",J.str(id)),("evidenceId",J.str(evidence)),("tool",J.str(tool)),
        ("startMs",Out.number(start)),("endMs",Out.number(end))])

def sample_report(sample: Polls.Sample) -> V.Json:
  match sample:
    case Polls.Sample{session,group,run,evidence,+anchor,+observed}:
      J.obj([("sessionKey",J.str(session)),("runSpanId",J.str(run)),("guardedPushSpanId",J.str(group)),
        ("guardedPushEvidenceId",J.str(evidence)),("fromMs",Out.number(anchor)),("untilMs",Out.number(Nat.add(anchor,300000n))),
        ("polls",Out.number(List.length(&2,Polls.Action,observed))),("actions",Out.array(~Polls.Action,~action_report,observed))])

def report(cohort: Polls.Cohort, from: Nat, until: Nat, method: String) -> V.Json:
  match cohort:
    case Polls.Cohort{coverage,cutoff,count,median,observed}:
      J.obj([("observer",J.str(method)),("fromMs",Out.number(from)),("untilMs",Out.number(until)),
        ("cutoffMs",Out.number(cutoff)),("coverage",J.str(coverage)),("sessionCount",Out.number(count)),
        ("medianTwicePolls",Out.optional(Nat,Out.number,median)),
        ("sessions",Out.array(~Polls.Sample,~sample_report,observed))])

def render(id: String, +mode: String, +registered: Nat, +base: Polls.Cohort, +out: Polls.Cohort,
    +minimum: Nat, +ratio: Nat, base_window: S.TrialWindow, out_window: S.TrialWindow) -> V.Json:
  match base_window out_window:
    case S.TrialWindow{a,b} S.TrialWindow{c,d}:
      +status = Polls.verdict(Polls.late(base,String.eq(mode,"prospective"),registered),
        Polls.baseline_ready(base,minimum),base,out,minimum,ratio)
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("trialId",J.str(id)),("mode",J.str(mode)),
        ("scope",J.str("coding_agent_session")),("metric",J.str("guarded-push-observed-polls")),
        ("intervention",J.str("use only the blocking wait tool to observe the running guarded push")),
        ("registeredMs",Out.number(registered)),("observationMs",Out.number(300000n)),
        ("maxRatioBps",Out.number(ratio)),("minSessions",Out.number(minimum)),("status",J.str(status)),
        ("baseline",report(base,a,b,"mixed_wait_and_exec")),("outcome",report(out,c,d,"wait_only"))])

def result(prediction: S.Trial, baseline: Polls.Snapshot, outcome: Polls.Snapshot) -> V.Json:
  match prediction:
    case S.Trial{id,+mode,_,registered,+base_window,+out_window,minimum,ratio}:
      +base = Polls.cohort(base_window,baseline,True{},Map.new(&2,Bool))
      +out = Polls.cohort(out_window,outcome,False{},Polls.exclude(String.eq(mode,"prospective"),base))
      render(id,mode,registered,base,out,minimum,ratio,base_window,out_window)

def run(valid: Bool, prediction: S.Trial, +request: V.Json) -> IO(Unit):
  match valid:
    case False{}: IO.die(Unit,1,"Invalid session scorecard trial")
    case True{}:
      baseline = snapshot(In.wire(12n,J.get(request,"baseline")))
      outcome = snapshot(In.wire(12n,J.get(request,"outcome")))
      IO.print(J.print(result(prediction,baseline,outcome)))

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{+doc}:
      +prediction = Dec.trial(In.wire(4n,J.get(doc,"trial")))
      run(S.valid_design(prediction),prediction,doc)
    case None{}: IO.die(Unit,1,"Expected a JSON session scorecard request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
