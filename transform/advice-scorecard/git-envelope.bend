import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W
import ../native/input.bend as In
import ../native/output.bend as Out
import ../ci-verifier/trend.bend as Trend
import ./score.bend as S
import ./trial-input.bend as Dec

type Action is Data:
  Action{session: String, run: String, id: String, evidence: String, start: Nat, end: Nat}

type Snapshot is Data:
  Snapshot{start: Nat, cutoff: Nat, partial: Bool, rows: List<&2,Action>}

type Forecast is Data:
  Forecast{id: String, registered: Nat, baseline_cutoff: Nat, from: Nat, until: Nat, limit: Nat, min: Nat}

type Cohort is Data:
  Cohort{coverage: String, cutoff: Nat, count: Nat, median_twice: Maybe<&2,Nat>, samples: List<&2,Action>}

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../native/stdin.c"

def actions(rows: List<&2,W.Value>) -> List<&2,Action>:
  match rows:
    case []: []
    case +doc <> rest:
      Action{W.field(doc,"session_key"),W.field(doc,"run_span_id"),W.field(doc,"action_span_id"),
        W.field(doc,"evidence_id"),Dec.nat(doc,"start_ms"),Dec.nat(doc,"end_ms")} <> actions(rest)

def partial(value: W.Value) -> Bool:
  match value:
    case W.BoolValue{False{}}: False{}
    case _: True{}

def snapshot_fields(+pub: W.Value, rows: W.Value) -> Snapshot:
  match rows:
    case W.ArrayValue{items}:
      Snapshot{Dec.nat(pub,"window_start_ms"),Dec.nat(pub,"cutoff_ms"),partial(W.at(pub,"partial")),actions(items)}
    case _: Snapshot{0n,0n,True{},[]}

def snapshot(+doc: W.Value) -> Snapshot:
  snapshot_fields(W.at(doc,"publication"),W.at(doc,"actions"))

def forecast(+doc: W.Value) -> Forecast:
  Forecast{W.field(doc,"id"),Dec.nat(doc,"registrationMs"),Dec.nat(doc,"baselineCutoffMs"),
    Dec.nat(doc,"outcomeFromMs"),Dec.nat(doc,"outcomeToMs"),Dec.nat(doc,"maximumMedianMs"),Dec.nat(doc,"minSessions")}

def valid(item: Forecast) -> Bool:
  match item:
    case Forecast{id,+registered,+cutoff,+from,until,_,+minimum}:
      S.all([Bool.not(String.is_empty(id)),Nat.is_gt(cutoff,0n),Nat.is_le(cutoff,registered),
        Nat.is_lt(registered,from),Nat.is_lt(from,until),Nat.is_ge(minimum,2n),Nat.is_le(minimum,80n)])

def by_start(a: Action, b: Action) -> Bool:
  match a b:
    case Action{session,_,id,_,+x,_} Action{other,_,other_id,_,+y,_}:
      Bool.pick(Bool,Nat.is_eq(x,y),String.is_lt(W.key(session,id),W.key(other,other_id)),Nat.is_lt(x,y))

def eligible(item: Action, +from: Nat, +until: Nat) -> Bool:
  match item:
    case Action{session,run,id,evidence,+start,+end}:
      S.all([W.named(session),W.named(run),String.starts_with(id,"codex:"),W.named(evidence),
        Nat.is_le(from,start),Nat.is_lt(start,until),Nat.is_le(start,end),Nat.is_le(end,until)])

def session(item: Action) -> String:
  match item:
    case Action{key,_,_,_,_,_}: key

def cohort_rows(rows: List<&2,Action>, +from: Nat, +until: Nat, +seen: Map<&2,Bool>) -> List<&2,Action>:
  match rows:
    case []: []
    case +row <> rest:
      +key = session(row)
      +keep = Bool.and(eligible(row,from,until),Bool.not(S.was_seen(Map.has(&2,Bool,seen,key))))
      +next = Bool.pick(Map<&2,Bool>,keep,Map.set(&2,Bool,seen,key,True{}),seen)
      +tail = cohort_rows(rest,from,until,next)
      Bool.pick(List<&2,Action>,keep,row <> tail,tail)

def doubled_ms(rows: List<&2,Action>) -> List<&2,Nat>:
  match rows:
    case []: []
    case Action{_,_,_,_,start,end} <> rest: Nat.mul(2n,Nat.sub(end,start)) <> doubled_ms(rest)

def cohort(source: Snapshot, +from: Nat, +until: Nat, exclude: Map<&2,Bool>) -> Cohort:
  match source:
    case Snapshot{+start,+cutoff,partial,+rows}:
      +samples = cohort_rows(List.sort(~Action,~by_start,rows),from,until,exclude)
      +count = List.length(&2,Action,samples)
      +complete = S.all([Nat.is_gt(start,0n),Nat.is_le(start,from),Bool.not(partial),Nat.is_lt(List.length(&2,Action,rows),81n)])
      Cohort{S.coverage(Nat.is_eq(cutoff,0n),Nat.is_lt(cutoff,until),Bool.not(complete),False{}),
        cutoff,count,Trend.median(count,doubled_ms(samples)),samples}

def baseline_cohort(+source: Snapshot, until: Nat) -> Cohort:
  match source:
    case Snapshot{start,_,_,_}: cohort(source,start,until,Map.new(&2,Bool))

def excluded(rows: List<&2,Action>, seen: Map<&2,Bool>) -> Map<&2,Bool>:
  match rows:
    case []: seen
    case row <> rest: excluded(rest,Map.set(&2,Bool,seen,session(row),True{}))

def baseline_sessions(base: Cohort) -> Map<&2,Bool>:
  match base:
    case Cohort{_,_,_,_,rows}: excluded(rows,Map.new(&2,Bool))

def baseline_ready(base: Cohort, expected: Nat, minimum: Nat) -> Bool:
  match base:
    case Cohort{"retained",cutoff,n,_,_}: Bool.and(Nat.is_eq(cutoff,expected),Nat.is_ge(n,minimum))
    case _: False{}

def threshold(observed: Maybe<&2,Nat>, limit: Nat) -> String:
  match observed:
    case Some{twice}: Bool.pick(String,Nat.is_le(twice,Nat.mul(2n,limit)),"met","missed")
    case None{}: "insufficient_session_history"

def decide(coverage: String, enough: Bool, median: Maybe<&2,Nat>, limit: Nat) -> String:
  match coverage:
    case "retained": Bool.pick(String,enough,threshold(median,limit),"insufficient_session_history")
    case "window_open": "pending"
    case "unavailable": "pending"
    case _: "insufficient_session_history"

def verdict(ready: Bool, outcome: Cohort, minimum: Nat, limit: Nat) -> String:
  match ready outcome:
    case True{} Cohort{coverage,_,count,median,_}: decide(coverage,Nat.is_ge(count,minimum),median,limit)
    case _ _: "insufficient_session_history"

def action_report(item: Action) -> V.Json:
  match item:
    case Action{session,run,id,evidence,+start,+end}:
      J.obj([("sessionKey",J.str(session)),("runSpanId",J.str(run)),("actionSpanId",J.str(id)),
        ("evidenceId",J.str(evidence)),("startMs",Out.number(start)),("endMs",Out.number(end)),
        ("envelopeMs",Out.number(Nat.sub(end,start)))])

def cohort_report(item: Cohort) -> V.Json:
  match item:
    case Cohort{coverage,cutoff,count,median,rows}:
      J.obj([("coverage",J.str(coverage)),("cutoffMs",Out.number(cutoff)),("sessionCount",Out.number(count)),
        ("medianTwiceMs",Out.optional(Nat,Out.number,median)),("sessions",Out.array(~Action,~action_report,rows))])

def result(item: Forecast, baseline: Snapshot, outcome: Snapshot) -> V.Json:
  match item:
    case Forecast{id,registered,+baseline_cutoff,+from,+until,+limit,+minimum}:
      +base = baseline_cohort(baseline,baseline_cutoff)
      +later = cohort(outcome,from,until,baseline_sessions(base))
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("mode",J.str("prospective")),
        ("scope",J.str("coding_agent_session")),("metric",J.str("standalone-git-status-tool-envelope-ms")),
        ("trialId",J.str(id)),("registeredMs",Out.number(registered)),("outcomeFromMs",Out.number(from)),
        ("outcomeToMs",Out.number(until)),("maximumMedianMs",Out.number(limit)),("minSessions",Out.number(minimum)),
        ("status",J.str(verdict(baseline_ready(base,baseline_cutoff,minimum),later,minimum,limit))),
        ("baseline",cohort_report(base)),("outcome",cohort_report(later))])

def evaluate(ok: Bool, item: Forecast, +doc: V.Json) -> IO(Unit):
  match ok:
    case True{}: IO.print(J.print(result(item,snapshot(In.wire(8n,J.get(doc,"baseline"))),
      snapshot(In.wire(8n,J.get(doc,"outcome"))))))
    case False{}: IO.die(Unit,1,"Invalid Git envelope forecast")

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{+doc}:
      +raw = In.wire(4n,J.get(doc,"trial"))
      +item = forecast(raw)
      evaluate(S.all([valid(item),String.eq(W.field(raw,"metric"),"standalone-git-status-tool-envelope-ms"),
        String.eq(W.field(raw,"estimator"),"median")]),item,doc)
    case None{}: IO.die(Unit,1,"Expected a JSON Git envelope scorecard request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
