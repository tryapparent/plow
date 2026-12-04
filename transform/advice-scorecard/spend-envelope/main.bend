import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/input.bend as In
import ../../native/output.bend as Out
import ../session-cohort/main.bend as C
import ../score.bend as S
import ../trial-input.bend as Dec

type Revision is Data:
  Revision{pricing: String, attribution: String}

type Trial is Data:
  Trial{forecast: C.Forecast, baseline_from: Nat, revision: Revision, metric: String}

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../../native/stdin.c"

def revisions(+doc: W.Value) -> Revision:
  Revision{W.field(doc,"pricing_revision"),W.field(doc,"attribution_revision")}

def trial(+doc: W.Value) -> Trial:
  Trial{C.Forecast{W.field(doc,"id"),Dec.nat(doc,"registrationMs"),Dec.nat(doc,"baselineCutoffMs"),
    Dec.nat(doc,"outcomeFromMs"),Dec.nat(doc,"outcomeToMs"),Dec.nat(doc,"maximumMedianUsdNano"),Dec.nat(doc,"minSessions")},
    Dec.nat(doc,"baselineFromMs"),Revision{W.field(doc,"pricingRevision"),W.field(doc,"attributionRevision")},
    W.field(doc,"metric")}

def baseline_valid(from: Nat, item: C.Forecast) -> Bool:
  match item:
    case C.Forecast{_,_,cutoff,_,_,_,_}: Nat.is_lt(from,cutoff)

def supported(metric: String) -> Bool:
  match metric:
    case "first-priced-file-inspection-request-usd-nano": True{}
    case "first-priced-wait-request-usd-nano": True{}
    case _: False{}

def valid(item: Trial) -> Bool:
  match item:
    case Trial{+forecast,from,Revision{pricing,attribution},metric}:
      S.all([C.valid(forecast),baseline_valid(from,forecast),W.named(pricing),W.named(attribution),supported(metric)])

def matches(current: Revision, expected: Revision) -> Bool:
  match current expected:
    case Revision{price,attribution} Revision{p,a}: Bool.and(String.eq(price,p),String.eq(attribution,a))

def partial(value: W.Value) -> Bool:
  match value:
    case W.BoolValue{False{}}: False{}
    case _: True{}

def has_amount(value: Maybe<&2,Nat>) -> Bool:
  match value:
    case Some{_}: True{}
    case None{}: False{}

def evidence_id(+doc: W.Value, codex: String, event: String, +wait: Bool) -> String:
  Bool.pick(String,S.all([W.named(codex),W.named(event),has_amount(W.clock(doc,"estimated_usd_nano")),
    Nat.is_eq(String.length(W.field(doc,"source_line_sha256")),64n),W.named(W.field(doc,"source_timestamp_ns")),
    Bool.or(Bool.not(wait),String.eq(W.field(doc,"tool_name"),"wait"))]),
    W.field(doc,"evidence_id"),"")

def actions(rows: List<&2,W.Value>, +wait: Bool) -> List<&2,C.Action>:
  match rows:
    case []: []
    case +doc <> rest:
      +timestamp = Dec.nat(doc,"timestamp_ms")
      +codex = W.field(doc,"codex_session_id")
      +event = W.field(doc,"event_id")
      C.Action{W.field(doc,"session_key"),W.field(doc,"run_span_id"),W.field(doc,"action_span_id"),
        evidence_id(doc,codex,event,wait),timestamp,timestamp,Dec.nat(doc,"estimated_usd_nano"),codex,event,doc} <> actions(rest,wait)

def snapshot_fields(revision: Revision, +pub: W.Value, rows: W.Value, wait: Bool) -> C.Snapshot:
  match rows:
    case W.ArrayValue{items}:
      C.Snapshot{Dec.nat(pub,"window_start_ms"),Dec.nat(pub,"cutoff_ms"),
        Bool.or(partial(W.at(pub,"partial")),Bool.not(matches(revisions(pub),revision))),actions(items,wait)}
    case _: C.Snapshot{0n,0n,True{},[]}

def snapshot(revision: Revision, +doc: W.Value, wait: Bool) -> C.Snapshot:
  snapshot_fields(revision,W.at(doc,"publication"),W.at(doc,"actions"),wait)

def action_report(item: C.Action) -> V.Json:
  match item:
    case C.Action{session,run,id,evidence,at,_,cost,codex,event,+source}:
      J.obj([("sessionKey",J.str(session)),("runSpanId",J.str(run)),("actionSpanId",J.str(id)),
        ("evidenceId",J.str(evidence)),("codexSessionId",J.str(codex)),("eventId",J.str(event)),
        ("timestampMs",Out.number(at)),("estimatedUsdNano",Out.number(cost)),
        ("sourceLineSha256",J.str(W.field(source,"source_line_sha256"))),
        ("sourceTimestampNs",J.str(W.field(source,"source_timestamp_ns")))])

def cohort_report(item: C.Cohort) -> V.Json:
  match item:
    case C.Cohort{coverage,cutoff,count,median,rows}:
      J.obj([("coverage",J.str(coverage)),("cutoffMs",Out.number(cutoff)),("sessionCount",Out.number(count)),
        ("medianTwiceUsdNano",Out.optional(Nat,Out.number,median)),("sessions",Out.array(~C.Action,~action_report,rows))])

def revision_report(expected: Revision) -> V.Json:
  match expected:
    case Revision{price,attribution}: J.obj([("pricing",J.str(price)),("attribution",J.str(attribution))])

def published(doc: W.Value) -> Revision:
  revisions(W.at(doc,"publication"))

def result(item: Trial, +baseline: W.Value, +outcome: W.Value) -> V.Json:
  match item:
    case Trial{C.Forecast{id,registered,+baseline_cutoff,+from,+until,+limit,+minimum},baseline_from,+revision,+metric}:
      +wait = String.eq(metric,"first-priced-wait-request-usd-nano")
      +base = C.cohort(snapshot(revision,baseline,wait),baseline_from,baseline_cutoff,161n,Map.new(&2,Bool))
      +later = C.cohort(snapshot(revision,outcome,wait),from,until,161n,C.baseline_sessions(base))
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("mode",J.str("prospective")),
        ("scope",J.str("coding_agent_session")),("metric",J.str(metric)),
        ("trialId",J.str(id)),("registeredMs",Out.number(registered)),("outcomeFromMs",Out.number(from)),
        ("outcomeToMs",Out.number(until)),("maximumMedianUsdNano",Out.number(limit)),("minSessions",Out.number(minimum)),
        ("frozenRevision",revision_report(revision)),("baselineRevision",revision_report(published(baseline))),
        ("outcomeRevision",revision_report(published(outcome))),
        ("status",J.str(C.verdict(C.baseline_ready(base,baseline_cutoff,minimum),later,minimum,limit))),
        ("baseline",cohort_report(base)),("outcome",cohort_report(later))])

def evaluate(ok: Bool, item: Trial, +doc: V.Json) -> IO(Unit):
  match ok:
    case True{}: IO.print(J.print(result(item,In.wire(8n,J.get(doc,"baseline")),In.wire(8n,J.get(doc,"outcome")))))
    case False{}: IO.die(Unit,1,"Invalid priced request forecast")

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{+doc}:
      +raw = In.wire(4n,J.get(doc,"trial"))
      +item = trial(raw)
      evaluate(Bool.and(valid(item),String.eq(W.field(raw,"estimator"),"median")),item,doc)
    case None{}: IO.die(Unit,1,"Expected a JSON priced request scorecard request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
