import Base
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

type RolloutStep is Data:
  Step{session: String, line: String}
  Rejected{}

type ToolDetails is Data:
  ToolDetails{name: String, nested: String, command: List<&2,String>, exact: String, stdin: String}

def token_chars(text: String) -> Bool:
  match text:
    case SNil{}: True{}
    case SCon{head, tail}:
      +code = Char.to_u32(head)
      +digit = Bool.and(U32.is_ge(code, 48), U32.is_le(code, 57))
      +upper = Bool.and(U32.is_ge(code, 65), U32.is_le(code, 90))
      +lower = Bool.and(U32.is_ge(code, 97), U32.is_le(code, 122))
      +punctuation = Bool.or(U32.is_eq(code, 58), Bool.or(U32.is_eq(code, 45), U32.is_eq(code, 95)))
      Bool.and(Bool.or(Bool.or(digit, upper), Bool.or(lower, punctuation)), token_chars(tail))

def token(+text: String) -> Bool:
  +length = String.length(text)
  Bool.and(Bool.and(Nat.is_gt(length, 0n), Nat.is_le(length, 128n)), token_chars(text))

def namespace(parts: List<&2,String>) -> Bool:
  match parts:
    case []: True{}
    case item <> rest: Bool.and(token(item),namespace(rest))

def has_marker(+value: String,markers: List<&2,String>) -> Bool:
  match markers:
    case []: False{}
    case marker <> rest: Bool.or(String.contains(value,marker),has_marker(value,rest))

def tool_name(+name: String) -> String:
  +valid = Bool.and(Nat.is_le(String.length(name),128n),namespace(String.split(name,'.')))
  +lower = String.to_lower(name)
  +blocked = Bool.or(String.starts_with(lower,"sk-"),
    has_marker(lower,[":","sk-ant-","sk-proj-","ghp_","gho_","github_pat_","xoxb-","xoxp-"]))
  Bool.pick(String,Bool.and(valid,Bool.not(blocked)),name,"")

def shell_word(words: List<&2,String>) -> String:
  match words:
    case first <> _: first
    case []: ""

def shell_action(program: String, +words: List<&2,String>) -> String:
  match program words:
    case "cargo" +toolchain <> rest:
      Bool.pick(String,String.starts_with(toolchain,"+"),shell_word(rest),toolchain)
    case "npm" "run" <> "test" <> _: "run test"
    case _ other: shell_word(other)

def permitted_action(program: String, action: String) -> Bool:
  match program action:
    case "cargo" "build": True{}
    case "cargo" "check": True{}
    case "cargo" "test": True{}
    case "cargo" "clippy": True{}
    case "git" "push": True{}
    case "git" "fetch": True{}
    case "git" "commit": True{}
    case "git" "status": True{}
    case "git" "log": True{}
    case "git" "diff": True{}
    case "git" "show": True{}
    case "git" "rev-parse": True{}
    case "gh" "pr": True{}
    case "gh" "run": True{}
    case "node" "--test": True{}
    case "npm" "test": True{}
    case "npm" "run test": True{}
    case "npm" "ci": True{}
    case _ _: False{}

def permitted_program(program: String) -> Bool:
  match program:
    case "cargo": True{}
    case "git": True{}
    case "gh": True{}
    case "node": True{}
    case "npm": True{}
    case "docker": True{}
    case "t3-build": True{}
    case "mkdir": True{}
    case "mktemp": True{}
    case "echo": True{}
    case "printf": True{}
    case "test": True{}
    case "rg": True{}
    case "cat": True{}
    case "ls": True{}
    case "tail": True{}
    case "sed": True{}
    case _: False{}

def shell_preview(words: List<&2,String>) -> String:
  match words:
    case []: ""
    case +program <> rest:
      +action = shell_action(program,rest)
      Bool.pick(String,permitted_action(program,action),String.concat([program," ",action]),
        Bool.pick(String,permitted_program(program),program,""))

def shell_input(words: List<&2,String>, exact: String) -> String:
  +preview = shell_preview(words)
  +trimmed = Bool.and(Bool.not(String.is_empty(preview)),Bool.not(String.eq(preview,exact)))
  Bool.pick(String,trimmed,String.append(preview," [arguments omitted]"),preview)

def stdin_input(value: String) -> String:
  match value:
    case "empty": "write_stdin (empty input)"
    case "nonempty": "write_stdin (input redacted)"
    case _: ""

def exec_input(nested: String, command: List<&2,String>, exact: String, stdin: String) -> String:
  match nested:
    case "write_stdin": stdin_input(stdin)
    case "exec_command":
      +input = shell_input(command,exact)
      String.append("exec_command: ",Bool.pick(String,String.is_empty(input),"[input redacted]",input))
    case _: ""

def tool_input(name: String, nested: String, command: List<&2,String>, exact: String, stdin: String) -> String:
  match name:
    case "exec": exec_input(nested,command,exact,stdin)
    case "functions.exec": exec_input(nested,command,exact,stdin)
    case "exec_command": shell_input(command,exact)
    case "functions.exec_command": shell_input(command,exact)
    case "unified_exec.exec_command": shell_input(command,exact)
    case "shell_command": shell_input(command,exact)
    case "write_stdin": stdin_input(stdin)
    case "functions.write_stdin": stdin_input(stdin)
    case "unified_exec.write_stdin": stdin_input(stdin)
    case _: ""

def text_field(key: String, value: String) -> Bytes.Bytes & Json.Val:
  (Json.utf8(key), Json.Str{Json.utf8(value)})

def add_tool_field(absent: Bool, key: String, value: String, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match absent:
    case True{}: tail
    case False{}: text_field(key,value) <> tail

def optional_tool_field(key: String, +value: String, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  add_tool_field(String.is_empty(value),key,value,tail)

def tool_fields(kind: String, details: ToolDetails, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match kind details:
    case "function_call" ToolDetails{raw,nested,command,exact,stdin}:
      +name = tool_name(raw)
      optional_tool_field("toolName",name,optional_tool_field("toolInput",tool_input(name,nested,command,exact,stdin),tail))
    case _ _: tail

def clock_field(key: String, value: Nat) -> Bytes.Bytes & Json.Val:
  (Json.utf8(key), Json.Num{Json.utf8(Nat.show(value))})

def render(value: Json.Val) -> String:
  Bytes.to_string(Json.encode.bytes(value))

def positive_clock(parsed: Maybe<&2, Nat>) -> Maybe<&2, Nat>:
  match parsed:
    case None{}: None{}
    case Some{+ms}:
      Bool.pick(Maybe<&2, Nat>, Nat.is_gt(ms, 0n), Some{ms}, None{})

def clock(value: String) -> Maybe<&2, Nat>:
  positive_clock(Nat.read(value))

def render_run(id: String, thread: String, session: String, started: Maybe<&2, Nat>,
    completed: Maybe<&2, Nat>) -> String:
  match started completed:
    case Some{+start} Some{+end}:
      Bool.pick(String, Nat.is_le(start, end), render(Json.Obj{[text_field("kind", "t3_run"),
        (Json.utf8("run"), Json.Obj{[text_field("id", id), text_field("threadId", thread),
          text_field("sessionId", session), clock_field("startedMs", start), clock_field("completedMs", end)]})]}), "")
    case _ _: ""

def run(+id: String, +thread: String, +session: String, started: String, completed: String) -> String:
  Bool.pick(String, Bool.and(token(id), Bool.and(token(thread), token(session))),
    render_run(id, thread, session, clock(started), clock(completed)), "")

def render_event(+kind: String, +session: String, call: String, timestamp: Maybe<&2, Nat>, ordinal: U32, details: ToolDetails) -> String:
  match timestamp:
    case Some{ms}:
      +id = String.append(session, String.append(":", Nat.show(U32.to_nat(ordinal))))
      render(Json.Obj{tool_fields(kind,details,[text_field("kind", kind), text_field("eventId", id),
        text_field("sessionId", session),text_field("callId", call), clock_field("timestampMs", ms)])})
    case None{}: ""

def event(kind: String, +session: String, +call: String, timestamp: String, ordinal: U32, details: ToolDetails) -> String:
  Bool.pick(String, Bool.and(token(call), Bool.not(String.is_empty(session))),
    render_event(kind, session, call, clock(timestamp), ordinal, details), "")

def rollout(+session: String, envelope: String, kind: String, +metadata_id: String, call_id: String,
    timestamp: String, ordinal: U32, details: ToolDetails) -> RolloutStep:
  match envelope:
    case "session_meta":
      Bool.pick(RolloutStep, Bool.and(token(metadata_id), Bool.or(String.is_empty(session), String.eq(session, metadata_id))),
        Step{metadata_id, ""}, Rejected{})
    case "response_item":
      match kind:
        case "function_call": Step{session, event("function_call", session, call_id, timestamp, ordinal, details)}
        case "function_call_output": Step{session, event("function_call_output", session, call_id, timestamp, ordinal, details)}
        case "custom_tool_call": Step{session, event("function_call", session, call_id, timestamp, ordinal, details)}
        case "custom_tool_call_output": Step{session, event("function_call_output", session, call_id, timestamp, ordinal, details)}
        case _: Step{session, ""}
    case _: Step{session, ""}

type T3Binding is Data:
  T3Binding{owner: String, driver: String, native_driver: String, strength: String, session: String, reference: String}

type T3Run is Data:
  T3Run{owner: String, id: String, started: String, completed: String, provider: String}

type Choice is Data:
  Missing{}
  Exact{value: String}
  Ambiguous{}

def select(matches: Bool, found: Choice, value: String) -> Choice:
  match matches found:
    case False{} unchanged: unchanged
    case True{} Missing{}: Exact{value}
    case True{} _: Ambiguous{}

def binding(+thread: String,+provider: String,refs: List<&2,T3Binding>,prior: Choice) -> Choice:
  match refs:
    case []: prior
    case T3Binding{owner,driver,native,strength,+session,reference} <> rest:
      +id = Bool.and(Bool.not(String.is_empty(provider)),String.eq(provider,reference))
      +kind = Bool.and(String.eq(driver,"codex"),Bool.and(String.eq(native,"codex"),String.eq(strength,"strong")))
      +matches = Bool.and(Bool.and(id,kind),Bool.and(String.eq(owner,thread),token(session)))
      binding(thread,provider,rest,select(matches,prior,session))

def chosen_run(choice: Choice) -> String:
  match choice:
    case Exact{value}: value
    case _: ""

def scoped_run(+thread: String, +wanted: String, +refs: List<&2,T3Binding>, runs: List<&2,T3Run>, found: Choice) -> Choice:
  match runs:
    case []: found
    case T3Run{owner,+id,started,completed,provider} <> rest:
      +matches = Bool.and(String.eq(owner,thread),String.eq(id,wanted))
      +session = chosen_run(binding(thread,provider,refs,Missing{}))
      scoped_run(thread,wanted,refs,rest,select(matches,found,run(id,thread,session,started,completed)))

def t3_run(thread: String, wanted: String, refs: List<&2,T3Binding>, runs: List<&2,T3Run>) -> String:
  chosen_run(scoped_run(thread,wanted,refs,runs,Missing{}))
