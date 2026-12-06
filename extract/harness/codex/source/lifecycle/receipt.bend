import Base
import ../../../../readers/project.bend as P
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

def recognized(+raw: String) -> Bool:
  List.contains(~String,~String.eq,["active","idle","notLoaded","systemError"],raw)

def wait_state(approval: String, input: String) -> String:
  match approval input:
    case "true" "true": "waiting"
    case "true" _: "waiting_for_approval"
    case _ "true": "waiting_for_input"
    case _ _: "running"

def state(raw: String, approval: String, input: String) -> String:
  match raw:
    case "active": wait_state(approval,input)
    case "idle": "idle"
    case _: "unknown"

def turn_fields(raw: String, +turn: String, at: Nat, latest: Maybe<&2,Nat>) -> List<&1,Bytes.Bytes & J.Val>:
  match latest:
    case None{}: []
    case Some{+witness}:
      +valid = Bool.and(String.eq(raw,"active"),Bool.and(P.token(turn),Nat.is_le(at,witness)))
      Bool.pick(List<&1,Bytes.Bytes & J.Val>,valid,[P.text_field("activeTurnId",turn),P.clock_field("turnObservedMs",witness)],[])

def observation_at(+scope: String, +id: String, title: String, +raw: String, approval: String, input: String,
    turn: String, turn_clock: String, clock: Maybe<&2,Nat>) -> String:
  match clock:
    case None{}: ""
    case Some{+at}:
      +key = String.concat(["codex:",scope,":",id])
      +valid = Bool.and(P.token(scope),Bool.and(P.token(id),recognized(raw)))
      row : J.Val = J.Obj{List.append(&1,Bytes.Bytes & J.Val,[
        P.text_field("kind","codex_thread_observation"),P.clock_field("schemaVersion",2n),
        P.text_field("eventId",String.concat([key,":observation:",Nat.show(at)])),
        P.text_field("scope",scope),P.text_field("threadKey",key),P.text_field("sessionId",id),
        P.text_field("title",P.thread_title(title)),P.text_field("status",state(raw,approval,input)),
        P.clock_field("observedMs",at),P.clock_field("timestampMs",at)],
        turn_fields(raw,turn,at,P.clock(turn_clock)))}
      Bool.pick(String,valid,P.render(row),"")

def observation(scope: String, id: String, title: String, raw: String, approval: String, input: String,
    clock: String, turn: String, turn_clock: String) -> String:
  observation_at(scope,id,title,raw,approval,input,turn,turn_clock,P.clock(clock))

def coverage_at(+scope: String, clock: Maybe<&2,Nat>, partial: String) -> String:
  match clock:
    case None{}: ""
    case Some{+at}:
      row : J.Val = J.Obj{[
        P.text_field("kind","codex_thread_observation_coverage"),P.clock_field("schemaVersion",2n),
        P.text_field("eventId",String.concat(["codex:",scope,":poll:",Nat.show(at)])),P.text_field("scope",scope),
        P.clock_field("observedMs",at),P.clock_field("timestampMs",at),
        (J.utf8("partial"),J.Flag{String.eq(partial,"true")})]}
      Bool.pick(String,P.token(scope),P.render(row),"")

def coverage(scope: String, clock: String, partial: String) -> String:
  coverage_at(scope,P.clock(clock),partial)
