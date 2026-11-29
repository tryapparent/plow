import Base
import ../activity.bend as A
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

def record(+source: String, +row: W.Value) -> S.Evidence:
  +label = field(W.at(row,"kind"))
  +run = W.at(row,"run")
  S.Evidence{source,kind(source,label),
    field(coalesce([W.at(row,"eventId"),W.at(run,"id")])),
    field(coalesce([W.at(row,"threadKey"),W.at(run,"threadId"),W.at(row,"threadId")])),
    field(coalesce([W.at(run,"id"),W.at(row,"t3RunId"),text_id(W.at(row,"runId"))])),
    field(coalesce([W.at(run,"sessionId"),W.at(row,"sessionId"),W.at(row,"program")])),
    group(label,row),field(coalesce([W.at(run,"status"),W.at(row,"conclusion"),W.at(row,"status")])),
    I.value(W.nat(coalesce([W.at(row,"timestampMs"),W.at(run,"completedMs")]))),
    I.clock(row,"observedMs"),
    I.value(W.nat(coalesce([W.at(row,"revisionMs"),W.at(row,"sourceUpdatedMs"),W.at(row,"updatedMs"),W.at(row,"observedMs")]))),
    I.value(W.nat(coalesce([W.at(run,"requestedMs"),W.at(row,"requestedMs"),W.at(row,"createdMs"),W.at(row,"oldestSourceMs"),W.at(row,"stepNumber")]))),
    I.value(W.nat(coalesce([W.at(run,"startedMs"),W.at(row,"executionStartedMs"),W.at(row,"startedMs"),start_clock(row,label,has(row,"cutoffMs"))]))),
    I.value(W.nat(coalesce([W.at(run,"completedMs"),W.at(row,"executionCompletedMs"),W.at(row,"completedMs")]))),
    field(W.at(row,"repository")),W.text(text_id(W.at(row,"attempt"))),
    field(W.at(row,"headSha")),W.text(text_id(W.at(row,"jobId")))}

def split(rows: List<&2,W.InputRow>, +records: List<&2,S.Evidence>, +codex: List<&2,W.InputRow>) -> (List<&2,S.Evidence> & List<&2,W.InputRow>):
  match rows:
    case []: (List.reverse(&2,S.Evidence,records),List.reverse(&2,W.InputRow,codex))
    case W.InputRow{encoded,+row} <> rest:
      +source = field(W.at(W.at(W.at(row,"reference"),"labels"),"plow_source"))
      +is_codex = String.eq(source,"codex_history")
      split(rest,Bool.pick(List<&2,S.Evidence>,is_codex,records,record(source,W.at(row,"record")) <> records),
        Bool.pick(List<&2,W.InputRow>,is_codex,W.InputRow{encoded,row} <> codex,codex))

def publish(parts: List<&2,S.Evidence> & List<&2,W.InputRow>, +doc: W.Value) -> T.Publication:
  match parts:
    case (records,codex):
      A.thread_traces(records,codex,I.clock(doc,"windowStartMs"),I.clock(doc,"cutoffMs"),I.clock(doc,"observedMs"),
        W.flag(doc,"partial"),W.flag(doc,"t3Partial"),W.flag(doc,"ciPartial"))

def run(doc: W.Value, rows: List<&2,W.InputRow>) -> T.Publication:
  publish(split(rows,[],[]),doc)
