import Base
import ../../readers/project.bend as P
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json

import ./tool.bend as T

type RolloutStep is Data:
  Step{session: String, line: String}
  Rejected{}

type CaptureOwner is Data:
  Owner{session: String, mode: String, metadata: Bool, local: Bool}

def start_owner(+id: String, valid: Bool, plain: Bool, valid_fork: Bool) -> CaptureOwner:
  match valid plain valid_fork:
    case True{} True{} _: Owner{id,"regular",True{},True{}}
    case True{} False{} True{}: Owner{id,"fork_prefix",True{},False{}}
    case True{} False{} False{}: Owner{id,"unknown",False{},False{}}
    case False{} _ _: Owner{"","invalid",False{},False{}}

def capture_owner(+session: String, +mode: String, +envelope: String, kind: String, +id: String,
    +fork: String, thread: String) -> CaptureOwner:
  match mode:
    case "unknown": Owner{session,"unknown",False{},False{}}
    case "fork_prefix":
      +boundary = Bool.and(String.eq(envelope,"event_msg"),
        Bool.and(String.eq(kind,"thread_settings_applied"),String.eq(thread,session)))
      Bool.pick(CaptureOwner,boundary,
        Owner{session,"fork_local",False{},True{}},Owner{session,"fork_prefix",False{},False{}})
    case "fork_local":
      +conflict = Bool.and(String.eq(envelope,"session_meta"),Bool.not(String.eq(id,session)))
      Bool.pick(CaptureOwner,conflict,
        Owner{session,"unknown",False{},False{}},Owner{session,"fork_local",False{},True{}})
    case _:
      Bool.pick(CaptureOwner,String.eq(envelope,"session_meta"),
        start_owner(id,P.token(id),String.is_empty(fork),Bool.and(P.token(fork),Bool.not(String.eq(id,fork)))),
        Owner{session,mode,False{},Bool.not(String.is_empty(session))})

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
      Bool.pick(RolloutStep, P.token(metadata_id),
        Step{metadata_id, ""}, Rejected{})
    case "response_item":
      match kind:
        case "function_call": Step{session, event("function_call", session, call_id, timestamp, ordinal, details)}
        case "function_call_output": Step{session, event("function_call_output", session, call_id, timestamp, ordinal, details)}
        case "custom_tool_call": Step{session, event("function_call", session, call_id, timestamp, ordinal, details)}
        case "custom_tool_call_output": Step{session, event("function_call_output", session, call_id, timestamp, ordinal, details)}
        case _: Step{session, ""}
    case _: Step{session, ""}
