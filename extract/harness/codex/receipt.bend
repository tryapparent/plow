import Base
import ../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J

import ./tool.bend as T

def wrapped_shell_input(command: List<&2,String>, +exact: String, wrapper: String) -> String:
  +projected = T.shell_input(command,exact)
  Bool.pick(String,Bool.and(Bool.not(String.is_empty(exact)),String.eq(projected,exact)),wrapper,projected)

def clock_value(parsed: Maybe<&2,Nat>) -> Nat:
  match parsed:
    case Some{at}: at
    case None{}: 0n

def codex_kind(kind: String) -> String:
  match kind:
    case "function_call": "function_call"
    case "function_call_output": "function_call_output"
    case "custom_tool_call": "function_call"
    case "custom_tool_call_output": "function_call_output"
    case _: ""

def codex(wire_kind: String,+session: String,+call: String,clock: String, details: T.ToolDetails) -> String:
  +kind = codex_kind(wire_kind)
  +at = clock_value(P.clock(clock))
  +key = String.concat([session,":",call,":",kind,":",Nat.show(at)])
  +valid = Bool.and(P.token(session),Bool.and(P.token(call),Nat.is_gt(at,0n)))
  +type_valid = Bool.or(String.eq(kind,"function_call"),String.eq(kind,"function_call_output"))
  row : J.Val = J.Obj{T.tool_fields(kind,details,[P.text_field("kind",kind),P.text_field("eventId",String.append("codex:",Sha.hex_of_text(key))),P.text_field("sessionId",session),P.text_field("callId",call),P.clock_field("timestampMs",at)])}
  Bool.pick(String,Bool.and(valid,type_valid),P.render(row),"")
