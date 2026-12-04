import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/input.bend as In
import ../../native/output.bend as Out
import ../git-envelope.bend as Git
import ../run-timeline/main.bend as Runs
import ../session-cohort/main.bend as C
import ../spend-envelope/main.bend as Spend
import ../spend-envelope/codex-investigation.bend as Codex
import ../score.bend as S
import ../trial-input.bend as Dec

type Slot is Data:
  Slot{id: String, ordinal: Nat}

type Batch is Data:
  Batch{forecast: C.Forecast, metric: String, baseline_from: Nat, slots: List<&2,Slot>, revision: Spend.Revision}

type Assignment is Data:
  Assignment{slot: Slot, sample: Maybe<&2,C.Action>, status: String}

type Context is Data:
  Context{batch_id: String, metric: String, registered: Nat, from: Nat, until: Nat, cutoff: Nat, coverage: String, limit: Nat}

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../../native/stdin.c"

def slots(rows: List<&2,W.Value>) -> List<&2,Slot>:
  match rows:
    case []: []
    case +doc <> rest: Slot{W.field(doc,"id"),Dec.nat(doc,"ordinal")} <> slots(rest)

def valid_slots(rows: List<&2,Slot>, +ordinal: Nat, +seen: Map<&2,Bool>) -> Bool:
  match rows:
    case []: True{}
    case Slot{+id,n} <> rest:
      S.all([W.named(id),Nat.is_eq(ordinal,n),Bool.not(S.was_seen(Map.has(&2,Bool,seen,id))),
        valid_slots(rest,Nat.add(ordinal,1n),Map.set(&2,Bool,seen,id,True{}))])

def valid_baseline(from: Nat, item: C.Forecast) -> Bool:
  match item:
    case C.Forecast{_,_,cutoff,_,_,_,_}: Nat.is_lt(from,cutoff)

def supported(metric: String) -> Bool:
  match metric:
    case "first-git-inspection-session-envelope-ms": True{}
    case "first-file-inspection-session-envelope-ms": True{}
    case "first-codex-wait-tool-envelope-ms": True{}
    case "first-completed-agent-run-elapsed-ms": True{}
    case "first-priced-codex-investigation-request-usd-nano": True{}
    case _: False{}

def codex_cost(metric: String) -> Bool:
  String.eq(metric,"first-priced-codex-investigation-request-usd-nano")

def limit_name(metric: String) -> String:
  Bool.pick(String,codex_cost(metric),"maximumUsdNano","maximumEnvelopeMs")

def valid_revision(metric: String, value: Spend.Revision) -> Bool:
  match value:
    case Spend.Revision{pricing,attribution}:
      Bool.or(Bool.not(codex_cost(metric)),Bool.and(W.named(pricing),W.named(attribution)))

def valid(batch: Batch) -> Bool:
  match batch:
    case Batch{+forecast,+metric,from,+rows,revision}:
      +count = List.length(&2,Slot,rows)
      S.all([C.valid(forecast),supported(metric),valid_baseline(from,forecast),Nat.is_gt(count,0n),Nat.is_le(count,100n),
        valid_revision(metric,revision),valid_slots(rows,1n,Map.new(&2,Bool))])

def batch(+doc: W.Value) -> Batch:
  +metric = W.field(doc,"metric")
  Batch{C.Forecast{W.field(doc,"id"),Dec.nat(doc,"registrationMs"),Dec.nat(doc,"baselineCutoffMs"),
    Dec.nat(doc,"outcomeFromMs"),Dec.nat(doc,"outcomeToMs"),Dec.nat(doc,limit_name(metric)),
    Dec.nat(doc,"minBaselineSessions")},metric,Dec.nat(doc,"baselineFromMs"),slots(W.rows(W.at(doc,"predictions"))),
    Spend.Revision{W.field(doc,"pricingRevision"),W.field(doc,"attributionRevision")}}

def sample_status(action: C.Action, limit: Nat) -> String:
  match action:
    case C.Action{_,_,_,_,_,_,value,_,_,_}: Bool.pick(String,Nat.is_le(value,limit),"met","missed")

def no_samples(rows: List<&2,Slot>, +status: String) -> List<&2,Assignment>:
  match rows:
    case []: []
    case row <> rest: Assignment{row,None{},status} <> no_samples(rest,status)

def allocate(rows: List<&2,Slot>, samples: List<&2,C.Action>, +limit: Nat) -> List<&2,Assignment>:
  match rows:
    case []: []
    case row <> rest:
      match samples:
        case []:
          Assignment{row,None{},"insufficient_session_history"} <> no_samples(rest,"insufficient_session_history")
        case +action <> later:
          Assignment{row,Some{action},sample_status(action,limit)} <> allocate(rest,later,limit)

def assignments(ready: Bool, coverage: String, rows: List<&2,Slot>, samples: List<&2,C.Action>, limit: Nat) -> List<&2,Assignment>:
  match ready coverage:
    case False{} _: no_samples(rows,"insufficient_session_history")
    case True{} "retained": allocate(rows,samples,limit)
    case True{} "window_open": no_samples(rows,"pending")
    case True{} "unavailable": no_samples(rows,"pending")
    case True{} _: no_samples(rows,"insufficient_session_history")

def sample_report(metric: String, action: C.Action) -> V.Json:
  match metric:
    case "first-completed-agent-run-elapsed-ms": Runs.run_report(action)
    case "first-priced-codex-investigation-request-usd-nano": Codex.report(action)
    case _: Git.action_report(action)

def sample_rows(sample: Maybe<&2,C.Action>, metric: String) -> List<&2,V.Json>:
  match sample:
    case Some{action}: [sample_report(metric,action)]
    case None{}: []

def report(assigned: Assignment, context: Context) -> V.Json:
  match assigned context:
    case Assignment{Slot{id,ordinal},sample,status} Context{batch_id,+metric,registered,from,until,cutoff,coverage,limit}:
      +sessions = sample_rows(sample,metric)
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("mode",J.str("prospective")),
        ("scope",J.str("coding_agent_session")),("metric",J.str(metric)),
        ("trialId",J.str(id)),("batchId",J.str(batch_id)),("ordinal",Out.number(ordinal)),
        ("registeredMs",Out.number(registered)),("outcomeFromMs",Out.number(from)),("outcomeToMs",Out.number(until)),
        ("minSessions",Out.number(1n)),(limit_name(metric),Out.number(limit)),("status",J.str(status)),
        ("outcome",J.obj([("cutoffMs",Out.number(cutoff)),("coverage",J.str(coverage)),
          ("sessionCount",Out.number(List.length(&2,V.Json,sessions))),("sessions",Out.array(~V.Json,~(value => value),sessions))]))])

def reports(rows: List<&2,Assignment>, +context: Context) -> List<&2,V.Json>:
  match rows:
    case []: []
    case row <> rest: report(row,context) <> reports(rest,context)

def scored(ready: Bool, later: C.Cohort, rows: List<&2,Slot>, id: String, metric: String,
    registered: Nat, from: Nat, until: Nat, +limit: Nat) -> V.Json:
  match later:
    case C.Cohort{+coverage,cutoff,_,_,samples}:
      Out.array(~V.Json,~(value => value),reports(assignments(ready,coverage,rows,samples,limit),
        Context{id,metric,registered,from,until,cutoff,coverage,limit}))

def evidence_snapshot(metric: String, value: V.Json, revision: Spend.Revision) -> C.Snapshot:
  match metric:
    case "first-completed-agent-run-elapsed-ms": Runs.snapshot(In.wire(8n,value))
    case "first-codex-wait-tool-envelope-ms": Git.wait_snapshot(In.wire(8n,value))
    case "first-priced-codex-investigation-request-usd-nano": Codex.snapshot(revision,In.wire(8n,value))
    case _: Git.snapshot(In.wire(8n,value),True{})

def evidence_cohort(metric: String, source: C.Snapshot, from: Nat, until: Nat, excluded: Map<&2,Bool>) -> C.Cohort:
  match metric:
    case "first-completed-agent-run-elapsed-ms": C.cohort_for(source,"run:",from,until,161n,excluded)
    case "first-priced-codex-investigation-request-usd-nano": C.codex_session_cohort(source,from,until,161n,excluded)
    case _: C.cohort(source,from,until,321n,excluded)

def result(item: Batch, baseline: V.Json, outcome: V.Json) -> V.Json:
  match item:
    case Batch{C.Forecast{id,registered,+baseline_cutoff,+from,+until,limit,minimum},+metric,baseline_from,rows,+revision}:
      +base = evidence_cohort(metric,evidence_snapshot(metric,baseline,revision),baseline_from,baseline_cutoff,Map.new(&2,Bool))
      scored(C.baseline_ready(base,baseline_cutoff,minimum),
        evidence_cohort(metric,evidence_snapshot(metric,outcome,revision),from,until,C.baseline_sessions(base)),
        rows,id,metric,registered,from,until,limit)

def evaluate(ok: Bool, item: Batch, +doc: V.Json) -> IO(Unit):
  match ok:
    case True{}: IO.print(J.print(result(item,J.get(doc,"baseline"),J.get(doc,"outcome"))))
    case False{}: IO.die(Unit,1,"Invalid inspection batch forecast")

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{+doc}:
      +raw = In.wire(7n,J.get(doc,"trial"))
      +item = batch(raw)
      +metric = W.field(raw,"metric")
      +amount = Bool.or(Bool.not(codex_cost(metric)),Spend.has_amount(W.clock(raw,limit_name(metric))))
      evaluate(S.all([valid(item),String.eq(W.field(raw,"estimator"),"single-action"),amount]),item,doc)
    case None{}: IO.die(Unit,1,"Expected a JSON inspection batch request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
