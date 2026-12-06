import Base
import ../../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

def phase(kind: String) -> String:
  match kind:
    case "task_started": "started"
    case "task_complete": "completed"
    case "turn_aborted": "interrupted"
    case _: ""

def optional_clock(key: String, parsed: Maybe<&2,Nat>) -> Bytes.Bytes & J.Val:
  match parsed:
    case Some{at}: P.clock_field(key,at)
    case None{}: (J.utf8(key),J.Null{})

def optional_turn(+turn: String) -> J.Val:
  Bool.pick(J.Val,P.token(turn),J.Str{J.utf8(turn)},J.Null{})

def with_failure(failed: Bool, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match failed:
    case True{}: (J.utf8("failed"),J.Flag{True{}}) <> fields
    case False{}: fields

def render(+scope: String, +session: String, +turn: String, root: String,
    timestamp: Maybe<&2,Nat>, state: String, started: String, completed: String, failed: Bool) -> String:
  match timestamp state:
    case _ "": ""
    case Some{+at} +state:
      +identities = Bool.and(P.token(scope),Bool.and(P.token(session),P.token(turn)))
      +key = String.concat([scope,"/",session,"/",turn,"/",state,"/",Nat.show(at)])
      +event = String.append("codex-turn:",Sha.hex_of_text(key))
      row : J.Val = J.Obj{with_failure(Bool.and(String.eq(state,"completed"),failed),[
        P.text_field("kind","codex_turn"),P.text_field("eventId",event),P.text_field("scope",scope),
        P.text_field("threadKey",String.concat(["codex:",scope,":",session])),
        P.text_field("sessionId",session),P.text_field("turnId",turn),P.text_field("phase",state),
        (J.utf8("rootTurnId"),optional_turn(root)),P.clock_field("timestampMs",at),
        optional_clock("startedSeconds",P.clock(started)),optional_clock("completedSeconds",P.clock(completed))])}
      Bool.pick(String,identities,P.render(row),"")
    case _ _: ""

def receipt(kind: String, scope: String, session: String, turn: String, root: String,
    timestamp: String, started: String, completed: String, failed: Bool) -> String:
  render(scope,session,turn,root,P.clock(timestamp),phase(kind),started,completed,failed)
