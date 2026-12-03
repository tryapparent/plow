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

def codex_tool(request: Bool, +row: W.Value) -> E.ToolDetail:
  match request:
    case False{}: E.ToolDetail{"", "", "", 0n, "", bounded(W.field(row,"waitResult"),160n), bounded(W.field(row,"waitPhase"),300n)}
    case True{}:
      +name = bounded(W.field(row, "toolName"), 128n)
      +input = Bool.pick(String, W.named(name), bounded(W.field(row, "toolInput"), 1038n), "")
      E.ToolDetail{name, input, bounded(W.field(row, "commandMatch"), 519n), preview_revision(W.nat(W.at(row,"toolInputRevision"))), bounded(W.field(row,"waitRequest"),300n), "", ""}

def codex_event(+row: W.Value, +kind: String, ref: E.Reference, syntax: C.Syntax, +clock: Maybe<&2, Nat>) -> E.Row:
  +is_end = String.eq(kind, "end")
  E.make("codex_history", W.field(row, "sessionId"), W.field(row, "callId"), "", W.field(row, "eventId"), kind,
    Some{ref}, clock, Bool.pick(Maybe<&2, Nat>, is_end, None{}, clock), Bool.pick(Maybe<&2, Nat>, is_end, clock, None{}),
    None{}, "tool_envelope", "", syntax, codex_tool(Bool.not(is_end), row))

def command_plan(plan: Bash.CommandPlan) -> C.Syntax:
  match plan:
    case Bash.CommandPlan{Bash.CommandStage{Bash.CommandPart{_,_,_,category} <> []} <> []}:
      C.Syntax{"single",[C.Command{category,False{}}]}
    case _: C.Syntax{"",[]}

def decode(kind: String, +row: W.Value, ref: E.Reference, syntax: W.Value) -> E.Row:
  match kind:
    case "function_call": codex_event(row, "start", ref, command_plan(Bash.command_plan(syntax)), W.clock(row, "timestampMs"))
    case "function_call_output": codex_event(row, "end", ref, C.Syntax{"", []}, W.clock(row, "timestampMs"))
    case _: E.Ignore{}
