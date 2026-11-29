import Base
import ../../readers/project.bend as P
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json

import ./tool.bend as T

type RolloutStep is Data:
  Step{session: String, line: String}
  Rejected{}

def render_event(+kind: String, +session: String, call: String, timestamp: Maybe<&2, Nat>, ordinal: U32, details: T.ToolDetails) -> String:
  match timestamp:
    case Some{ms}:
      +id = String.append(session, String.append(":", Nat.show(U32.to_nat(ordinal))))
      P.render(Json.Obj{T.tool_fields(kind,details,[P.text_field("kind", kind), P.text_field("eventId", id),
        P.text_field("sessionId", session),P.text_field("callId", call), P.clock_field("timestampMs", ms)])})
    case None{}: ""

def event(kind: String, +session: String, +call: String, timestamp: String, ordinal: U32, details: T.ToolDetails) -> String:
  Bool.pick(String, Bool.and(P.token(call), Bool.not(String.is_empty(session))),
    render_event(kind, session, call, P.clock(timestamp), ordinal, details), "")

def rollout(+session: String, envelope: String, kind: String, +metadata_id: String, call_id: String,
    timestamp: String, ordinal: U32, details: T.ToolDetails) -> RolloutStep:
  match envelope:
    case "session_meta":
      Bool.pick(RolloutStep, Bool.and(P.token(metadata_id), Bool.or(String.is_empty(session), String.eq(session, metadata_id))),
        Step{metadata_id, ""}, Rejected{})
    case "response_item":
      match kind:
        case "function_call": Step{session, event("function_call", session, call_id, timestamp, ordinal, details)}
        case "function_call_output": Step{session, event("function_call_output", session, call_id, timestamp, ordinal, details)}
        case "custom_tool_call": Step{session, event("function_call", session, call_id, timestamp, ordinal, details)}
        case "custom_tool_call_output": Step{session, event("function_call_output", session, call_id, timestamp, ordinal, details)}
        case _: Step{session, ""}
    case _: Step{session, ""}
