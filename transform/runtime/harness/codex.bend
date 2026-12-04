import Base
import ../json.bend as W
import ../classify.bend as C
import ../event.bend as E
import ../shell-plan.bend as Bash

def bounded(+value: String, maximum: Nat) -> String:
  Bool.pick(String, Nat.is_le(String.length(value), maximum), value, "")

def preview_revision(value: Maybe<&2,Nat>) -> Nat:
  match value:
    case Some{revision}: revision
    case None{}: 0n

def nested_label(operation: String) -> String:
  match operation:
    case "mcp__plow_grafana__grafana_api_request": "Grafana API request"
    case "web__run": "Web search"
    case "apply_patch": "File editing"
    case "empty_process_poll": "Poll process output"
    case "write_stdin": "Process input/output"
    case _: ""

def tool_summary(operations: List<&2,String>, +label: String) -> String:
  match operations:
    case []: label
    case operation <> rest:
      Bool.pick(String,String.eq(nested_label(operation),label),tool_summary(rest,label),"")

def wrapper_summary(+operations: String, request: String, fingerprint: String) -> String:
  +parts = String.split(operations,',')
  +known = tool_summary(parts,nested_label(C.first(parts)))
  +label = Bool.pick(String,W.named(fingerprint),"Shell command · preview unavailable",
    Bool.pick(String,String.starts_with(request,"processes|"),"Poll multiple processes",known))
  Bool.pick(String,W.named(label),String.append("Wrapper details: ",label),"")

def call_preview(+name: String, input: String, operations: String, request: String, fingerprint: String, revision: Nat) -> String & Nat:
  match name input:
    case "" _: ("",0n)
    case _ "":
      (Bool.pick(String,String.eq(C.tool_leaf(name),"exec"),wrapper_summary(operations,request,fingerprint),""),0n)
    case _ _: (input,Nat.add(revision,1n))

def request_detail(name: String, fingerprint: String, wait: String, operations: String, stages: E.CommandStages, preview: String & Nat) -> E.ToolDetail:
  match preview:
    case (input,revision): E.ToolDetail{name,input,fingerprint,revision,wait,"","",operations,stages}

def codex_tool(request: Bool, +row: W.Value, stages: E.CommandStages) -> E.ToolDetail:
  match request:
    case False{}: E.ToolDetail{"", "", "", 0n, "", bounded(W.field(row,"waitResult"),160n), bounded(W.field(row,"waitPhase"),300n), "", E.no_stages()}
    case True{}:
      +name = bounded(W.field(row, "toolName"), 128n)
      +fingerprint = bounded(W.field(row, "commandMatch"), 519n)
      +wait = bounded(W.field(row,"waitRequest"),2400n)
      +operations = bounded(W.field(row,"nestedOperations"),1031n)
      +revision = preview_revision(W.nat(W.at(row,"toolInputRevision")))
      request_detail(name,fingerprint,wait,operations,stages,
        call_preview(name,bounded(W.field(row,"toolInput"),1038n),operations,wait,fingerprint,revision))

def command_summary(plan: Bash.CommandPlan) -> C.Syntax:
  match plan:
    case Bash.CommandPlan{Bash.CommandStage{Bash.CommandPart{_,_,_,category} <> []} <> []}:
      C.Syntax{"single",[C.Command{category,False{}}]}
    case _: C.Syntax{"",[]}

def codex_event(+row: W.Value, +kind: String, ref: E.Reference, +plan: Bash.CommandPlan, +clock: Maybe<&2, Nat>) -> E.Row:
  +is_end = String.eq(kind, "end")
  E.make("codex_history", W.field(row, "sessionId"), W.field(row, "callId"), "", W.field(row, "eventId"), kind,
    Some{ref}, clock, Bool.pick(Maybe<&2, Nat>, is_end, None{}, clock), Bool.pick(Maybe<&2, Nat>, is_end, clock, None{}),
    None{}, "tool_envelope", "", command_summary(plan), codex_tool(Bool.not(is_end), row, E.CommandStages{Bash.outline(plan),Bash.operation(plan)}))

def decode(kind: String, +row: W.Value, ref: E.Reference, syntax: W.Value) -> E.Row:
  match kind:
    case "function_call": codex_event(row, "start", ref, Bash.command_plan(syntax), W.clock(row, "timestampMs"))
    case "function_call_output": codex_event(row, "end", ref, Bash.CommandPlan{[]}, W.clock(row, "timestampMs"))
    case _: E.Ignore{}
