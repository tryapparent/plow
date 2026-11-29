import Base
import ../json.bend as W
import ../event.bend as E

def decode(kind: String, +row: W.Value, ref: E.Reference) -> E.Row:
  match kind:
    case "pi_tool_call": E.tool_receipt("pi_history", E.scoped_session(row), row, ref, "start")
    case "pi_tool_result": E.tool_receipt("pi_history", E.scoped_session(row), row, ref, "end")
    case _: E.Ignore{}
