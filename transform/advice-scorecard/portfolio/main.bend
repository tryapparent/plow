import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/input.bend as In
import ../../native/output.bend as Out
import ../trial-input.bend as Dec
import ../score.bend as S

type Record is Data:
  Record{id: String, original: String, status: String, keys: List<&2,String>}

type Index is Data:
  Index{trials: Map<&2,Nat>, actions: Map<&2,Nat>}

type Audit is Data:
  Audit{id: String, original: String, disposition: String}

type Counts is Data:
  Counts{met: Nat, missed: Nat}

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../../native/stdin.c"

def exact_key(session: String, run: String, +action: String, evidence: String) -> String:
  Bool.pick(String,S.all([W.named(session),W.named(run),String.starts_with(action,"codex:"),W.named(evidence)]),
    action,"")

def poll_keys(rows: List<&2,W.Value>, +session: String, +run: String, collected: List<&2,String>) -> List<&2,String>:
  match rows:
    case []: collected
    case +doc <> rest:
      poll_keys(rest,session,run,
        exact_key(session,run,W.field(doc,"spanId"),W.field(doc,"evidenceId")) <> collected)

def checked_polls(+rows: List<&2,W.Value>, session: String, run: String, +collected: List<&2,String>) -> List<&2,String>:
  Bool.pick(List<&2,String>,Nat.is_gt(List.length(&2,W.Value,rows),0n),
    poll_keys(rows,session,run,collected),"" <> collected)

def usage_key(+doc: W.Value) -> String:
  +codex = W.field(doc,"codexSessionId")
  +event = W.field(doc,"eventId")
  Bool.pick(String,S.all([W.named(codex),W.named(event),W.named(W.field(doc,"sourceTimestampNs")),
    Nat.is_eq(String.length(W.field(doc,"sourceLineSha256")),64n)]),
    String.append("usage:",W.key(codex,event)),"")

def standalone_key(+doc: W.Value) -> String:
  exact_key(W.field(doc,"sessionKey"),W.field(doc,"runSpanId"),W.field(doc,"actionSpanId"),W.field(doc,"evidenceId"))

def codex_action_key(+doc: W.Value) -> String:
  +session = W.field(doc,"codexSessionId")
  +invocation = W.field(doc,"invocationId")
  +id = String.append("codex:",W.key(session,invocation))
  Bool.pick(String,S.all([W.named(session),W.named(invocation),String.eq(W.field(doc,"sessionKey"),session),
    String.eq(W.field(doc,"source"),"codex_history"),String.eq(W.field(doc,"actionSpanId"),id),
    W.named(W.field(doc,"actionTimestampNs")),Nat.is_eq(String.length(W.field(doc,"actionLineSha256")),64n)]),id,"")

def run_key(+doc: W.Value) -> String:
  +session = W.field(doc,"sessionKey")
  +run = W.field(doc,"runSpanId")
  Bool.pick(String,S.all([W.named(session),String.starts_with(run,"run:"),String.eq(W.field(doc,"source"),"t3_history"),
    Nat.is_lt(Dec.nat(doc,"startMs"),Dec.nat(doc,"endMs"))]),String.append("completed-run:",W.key(session,run)),"")

def keys(metric: String, +doc: W.Value, collected: List<&2,String>) -> List<&2,String>:
  match metric:
    case "guarded-push-observed-polls":
      checked_polls(W.rows(W.at(doc,"actions")),W.field(doc,"sessionKey"),W.field(doc,"runSpanId"),collected)
    case "standalone-git-status-tool-envelope-ms": standalone_key(doc) <> collected
    case "first-git-inspection-session-envelope-ms": standalone_key(doc) <> collected
    case "first-file-inspection-session-envelope-ms": standalone_key(doc) <> collected
    case "first-codex-wait-tool-envelope-ms": standalone_key(doc) <> collected
    case "first-completed-agent-run-elapsed-ms": run_key(doc) <> collected
    case "first-completed-agent-run-observed-wait-ms": run_key(doc) <> collected
    case "first-priced-file-inspection-request-usd-nano":
      standalone_key(doc) <> usage_key(doc) <> collected
    case "first-priced-wait-request-usd-nano":
      standalone_key(doc) <> usage_key(doc) <> collected
    case "first-priced-codex-investigation-request-usd-nano":
      codex_action_key(doc) <> usage_key(doc) <> collected
    case _: "" <> collected

def session_keys(+metric: String, sessions: List<&2,W.Value>, collected: List<&2,String>) -> List<&2,String>:
  match sessions:
    case []: collected
    case row <> rest: session_keys(metric,rest,keys(metric,row,collected))

def is_verdict(status: String) -> Bool:
  match status:
    case "met": True{}
    case "missed": True{}
    case _: False{}

def populated(keys: List<&2,String>) -> Bool:
  match keys:
    case []: True{}
    case "" <> _: False{}
    case _ <> rest: populated(rest)

def outcome_closed(+doc: W.Value, +outcome: W.Value) -> Bool:
  +nested = Dec.nat(outcome,"untilMs")
  +until = Nat.max(nested,Dec.nat(doc,"outcomeToMs"))
  +from = Nat.max(Dec.nat(outcome,"fromMs"),Dec.nat(doc,"outcomeFromMs"))
  +registered = Dec.nat(doc,"registeredMs")
  S.all([Nat.is_gt(registered,0n),Nat.is_lt(registered,from),Nat.is_lt(from,until),
    Nat.is_ge(Dec.nat(outcome,"cutoffMs"),until),String.eq(W.field(outcome,"coverage"),"retained")])

def candidate(+doc: W.Value, +outcome: W.Value, +keys: List<&2,String>) -> Bool:
  +minimum = Dec.nat(doc,"minSessions")
  +count = Dec.nat(outcome,"sessionCount")
  S.all([outcome_closed(doc,outcome),Nat.is_gt(minimum,0n),Nat.is_ge(count,minimum),
    Nat.is_eq(count,List.length(&2,W.Value,W.rows(W.at(outcome,"sessions")))),
    Nat.is_ge(List.length(&2,String,keys),minimum),populated(keys)])

def record_prospective(+doc: W.Value, +outcome: W.Value) -> Record:
  +trial = W.field(doc,"trialId")
  +status = W.field(doc,"status")
  +evidence = session_keys(W.field(doc,"metric"),W.rows(W.at(outcome,"sessions")),[])
  +supported = Bool.and(String.eq(W.field(doc,"schema"),"plow-advice-scorecard-v1"),W.named(trial))
  +counted = Bool.and(supported,Bool.and(is_verdict(status),candidate(doc,outcome,evidence)))
  +disposition = Bool.pick(String,Bool.or(Bool.not(supported),Bool.and(is_verdict(status),Bool.not(counted))),
    "invalid_evidence",status)
  Record{trial,status,disposition,Bool.pick(List<&2,String>,counted,evidence,[])}

def record_scope(scope: String, mode: String, +doc: W.Value) -> Record:
  match scope mode:
    case "coding_agent_session" "prospective": record_prospective(doc,W.at(doc,"outcome"))
    case _ _: Record{W.field(doc,"trialId"),W.field(doc,"status"),"supporting_evidence",[]}

def records(rows: List<&2,W.Value>) -> List<&2,Record>:
  match rows:
    case []: []
    case +doc <> rest:
      record_scope(W.field(doc,"scope"),W.field(doc,"mode"),doc) <> records(rest)

def increment(found: Map<&2,Nat> & Nat, key: String) -> Map<&2,Nat>:
  match found:
    case (table,count): Map.set(&2,Nat,table,key,Nat.add(count,1n))

def add(table: Map<&2,Nat>, +key: String) -> Map<&2,Nat>:
  increment(Map.get(Nat,0n,table,key),key)

def index_actions(rows: List<&2,String>, table: Map<&2,Nat>) -> Map<&2,Nat>:
  match rows:
    case []: table
    case key <> rest: index_actions(rest,add(table,key))

def index(rows: List<&2,Record>, state: Index) -> Index:
  match rows state:
    case [] current: current
    case Record{id,_,_,keys} <> rest Index{trials,actions}:
      index(rest,Index{add(trials,id),index_actions(keys,actions)})

def repeated(found: Map<&2,Nat> & Nat) -> Bool:
  match found:
    case (_,value): Nat.is_gt(value,1n)

def reused(rows: List<&2,String>, +actions: Map<&2,Nat>) -> Bool:
  match rows:
    case []: False{}
    case key <> rest: Bool.or(repeated(Map.get(Nat,0n,actions,key)),reused(rest,actions))

def disposition(duplicate: Bool, collides: Bool, status: String) -> String:
  match duplicate collides:
    case True{} _: "duplicate_trial"
    case _ True{}: "reused_outcome_action"
    case _ _: status

def audit(row: Record, state: Index) -> Audit:
  match row state:
    case Record{+id,original,status,keys} Index{trials,actions}:
      Audit{id,original,disposition(repeated(Map.get(Nat,0n,trials,id)),reused(keys,actions),status)}

def audits(rows: List<&2,Record>, +state: Index) -> List<&2,Audit>:
  match rows:
    case []: []
    case row <> rest: audit(row,state) <> audits(rest,state)

def totals(rows: List<&2,Audit>, counts: Counts) -> Counts:
  match rows counts:
    case [] current: current
    case Audit{_,_,"met"} <> rest Counts{met,missed}: totals(rest,Counts{Nat.add(met,1n),missed})
    case Audit{_,_,"missed"} <> rest Counts{met,missed}: totals(rest,Counts{met,Nat.add(missed,1n)})
    case _ <> rest current: totals(rest,current)

def row_report(row: Audit) -> V.Json:
  match row:
    case Audit{id,original,status}: J.obj([("trialId",J.str(id)),("inputStatus",J.str(original)),("disposition",J.str(status))])

def report(counts: Counts, rows: List<&2,Audit>) -> V.Json:
  match counts:
    case Counts{+met,+missed}:
      J.obj([("schema",J.str("plow-prediction-portfolio-v1")),("verified",Out.number(Nat.add(met,missed))),
        ("met",Out.number(met)),("missed",Out.number(missed)),("results",Out.array(~Audit,~row_report,rows))])

def run(value: W.Value) -> IO(Unit):
  match value:
    case W.ArrayValue{items}:
      +rows = records(items)
      +checked = audits(rows,index(rows,Index{Map.new(&2,Nat),Map.new(&2,Nat)}))
      IO.print(J.print(report(totals(checked,Counts{0n,0n}),checked)))
    case _: IO.die(Unit,1,"Expected an array of replayed prediction scorecards")

def parsed(value: Maybe<&2,V.Json>) -> IO(Unit):
  match value:
    case Some{doc}: run(In.wire(14n,doc))
    case None{}: IO.die(Unit,1,"Invalid prediction portfolio JSON")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    parsed(J.parse(input))
