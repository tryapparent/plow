import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as Json
import ./input.bend as Input
import ../thread-trace/evidence.bend as A
import ../activity-spans.bend as S
import ../runtime/json.bend as W
import ../thread-trace.bend as T
import ../overview/activity-input.bend as I

def field(value: W.Value) -> String:
  +text = W.text(value)
  Bool.pick(String,Nat.is_le(String.length(text),768n),text,"")

def coalesce(values: List<&2,W.Value>) -> W.Value:
  match values:
    case []: W.NullValue{}
    case W.NullValue{} <> rest: coalesce(rest)
    case value <> _: value

def text_id(value: W.Value) -> W.Value:
  match value:
    case W.StringValue{s}: W.StringValue{s}
    case W.NumericValue{s}: W.StringValue{s}
    case W.BoolValue{True{}}: W.StringValue{"true"}
    case W.BoolValue{False{}}: W.StringValue{"false"}
    case _: W.StringValue{""}

def kind(source: String, label: String) -> String:
  match source label:
    case "t3_history" "t3_activity_run": "run"
    case "t3_history" "operation": "operation"
    case "t3_history" "t3_ci_link": "t3_ci_link"
    case "t3_history" "t3_pr_link": "t3_pr_link"
    case "t3_history" "t3_human_input": "t3_human_input"
    case "t3_history" "t3_notification": "t3_notification"
    case "t3_history" "t3_scheduled_trigger": "t3_scheduled_trigger"
    case "t3_history" "t3_agent_handoff": "t3_agent_handoff"
    case "t3_history" "t3_pr_watch_result": "t3_pr_watch_result"
    case "github_history" "github_actions_attempt": "github_actions_attempt"
    case "github_history" "github_actions_job": "github_actions_job"
    case "github_history" "github_actions_step": "github_actions_step"
    case _ _: ""

def group(label: String, +row: W.Value) -> String:
  match label:
    case "github_actions_job": field(W.at(row,"jobName"))
    case _: field(coalesce([W.at(row,"operation"),W.at(row,"action"),text_id(W.at(row,"prNumber"))]))

def start_fallback(+row: W.Value, label: String) -> W.Value:
  Bool.pick(W.Value,String.ends_with(label,"_coverage"),W.at(row,"timestampMs"),W.NullValue{})

def start_clock(+row: W.Value, label: String, has_cutoff: Bool) -> W.Value:
  Bool.pick(W.Value,has_cutoff,W.at(row,"cutoffMs"),start_fallback(row,label))

def has_field(fields: List<&2,W.Field>, +key: String) -> Bool:
  match fields:
    case []: False{}
    case W.Field{name,_} <> rest: Bool.or(String.eq(name,key),has_field(rest,key))

def has(row: W.Value, key: String) -> Bool:
  match row:
    case W.ObjectValue{fields}: has_field(fields,key)
    case _: False{}

def step_syntax(label: String, +row: W.Value, syntax: W.Value) -> W.Value:
  match label syntax:
    case "github_actions_step" W.ObjectValue{fields}:
      W.ObjectValue{W.Field{"stepName",W.at(row,"stepName")} <> W.Field{"scriptOperation",W.at(row,"scriptOperation")} <> W.Field{"scriptCommands",W.at(row,"scriptCommands")} <> fields}
    case "github_actions_step" _:
      W.ObjectValue{[W.Field{"stepName",W.at(row,"stepName")},W.Field{"scriptOperation",W.at(row,"scriptOperation")}, W.Field{"scriptCommands",W.at(row,"scriptCommands")}]}
    case _ other: other

def row_status(label: String, marker: W.Value, fallback: String) -> String:
  match label marker:
    case "github_actions_job" W.BoolValue{True{}}: "prior_attempt_execution"
    case _ _: fallback

def record(+source: String, +row: W.Value, syntax: W.Value) -> S.Evidence:
  +label = field(W.at(row,"kind"))
  +run = W.at(row,"run")
  S.Evidence{source,kind(source,label),
    field(coalesce([W.at(row,"eventId"),W.at(run,"id")])),
    field(coalesce([W.at(row,"threadKey"),W.at(run,"threadId"),W.at(row,"threadId")])),
    field(coalesce([W.at(run,"id"),W.at(row,"t3RunId"),text_id(W.at(row,"runId"))])),
    field(coalesce([W.at(run,"sessionId"),W.at(row,"sessionId"),W.at(row,"program")])),
    group(label,row),row_status(label,W.at(row,"priorAttemptExecution"),
      field(coalesce([W.at(run,"status"),W.at(row,"conclusion"),W.at(row,"status")]))),
    I.value(W.nat(coalesce([W.at(row,"timestampMs"),W.at(run,"completedMs")]))),
    I.clock(row,"observedMs"),
    I.value(W.nat(coalesce([W.at(row,"revisionMs"),W.at(row,"sourceUpdatedMs"),W.at(row,"updatedMs"),W.at(row,"observedMs")]))),
    I.value(W.nat(coalesce([W.at(run,"requestedMs"),W.at(row,"requestedMs"),W.at(row,"createdMs"),W.at(row,"oldestSourceMs"),W.at(row,"stepNumber")]))),
    I.value(W.nat(coalesce([W.at(run,"startedMs"),W.at(row,"executionStartedMs"),W.at(row,"startedMs"),start_clock(row,label,has(row,"cutoffMs"))]))),
    I.value(W.nat(coalesce([W.at(run,"completedMs"),W.at(row,"executionCompletedMs"),W.at(row,"completedMs")]))),
    field(W.at(row,"repository")),W.text(text_id(W.at(row,"attempt"))),
    field(W.at(row,"headSha")),W.text(text_id(W.at(row,"jobId"))),field(W.at(row,"toolInput")),S.ToolEvidence{field(W.at(row,"commandMatch")),step_syntax(label,row,syntax)}}

type Rows is Data:
  Rows{records: List<&2,S.Evidence>, codex: List<&2,W.InputRow>}

def codex_call(+record: Json.Json) -> W.Value:
  W.ObjectValue{[
    Input.selected_field(record,"kind"),Input.selected_field(record,"sessionId"),
    Input.selected_field(record,"callId"),Input.selected_field(record,"eventId"),
    Input.selected_field(record,"timestampMs"),Input.selected_field(record,"toolName"),
    Input.selected_field(record,"toolInput"),Input.selected_field(record,"toolInputRevision"),Input.selected_field(record,"commandMatch"),
    Input.selected_field(record,"waitRequest"),Input.selected_field(record,"waitResult"),Input.selected_field(record,"waitPhase"),Input.selected_field(record,"nestedOperations")]}

def codex_record(kind: String, record: Json.Json) -> W.Value:
  match kind:
    case "codex_turn": Input.wire(4n,record)
    case "codex_pr_link": Input.wire(4n,record)
    case _: codex_call(record)

def add_row(source: String, ref: W.Value, +raw: Json.Json, syntax: W.Value, rows: Rows) -> Rows:
  match source rows:
    case "codex_history" Rows{records,codex}:
      +kind = field(Input.wire(2n,J.get(raw,"kind")))
      Rows{records,W.InputRow{"",W.ObjectValue{[W.Field{"reference",ref},W.Field{"record",codex_record(kind,raw)}]}} <> codex}
    case "codex_thread_observation" Rows{records,codex}:
      Rows{records,W.InputRow{"",W.ObjectValue{[W.Field{"reference",ref},W.Field{"record",Input.wire(4n,raw)}]}} <> codex}
    case source Rows{records,codex}:
      Rows{record(source,Input.wire(33n,raw),syntax) <> records,codex}

def append_row(+row: Json.Json, rows: Rows) -> Rows:
  +ref = Input.wire(33n,J.get(row,"reference"))
  add_row(field(W.at(W.at(ref,"labels"),"plow_source")),ref,J.get(row,"record"),Input.wire(33n,J.get(row,"syntax")),rows)

def split(rows: Json.Json, collected: Rows) -> Rows:
  match rows:
    case Json.JCons{row,rest}: split(rest,append_row(row,collected))
    case _: collected

def publish(parts: Rows, +doc: W.Value) -> T.Publication:
  match parts:
    case Rows{records,codex}:
      A.thread_traces(List.reverse(&2,S.Evidence,records),List.reverse(&2,W.InputRow,codex),I.clock(doc,"windowStartMs"),I.clock(doc,"cutoffMs"),I.clock(doc,"observedMs"),
        W.flag(doc,"partial"),W.flag(doc,"t3Partial"),W.flag(doc,"ciPartial"))

def run(doc: W.Value, rows: Json.Json) -> T.Publication:
  publish(split(rows,Rows{[],[]}),doc)
