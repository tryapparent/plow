import Base
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

import ../../readers/project.bend as P

type ToolDetails is Data:
  ToolDetails{name: String, nested: String, command: List<&2,String>, exact: String, stdin: String, commandMatch: String}

def namespace(parts: List<&2,String>) -> Bool:
  match parts:
    case []: True{}
    case item <> rest: Bool.and(P.token(item),namespace(rest))

def tool_name(+name: String) -> String:
  +valid = Bool.and(Nat.is_le(String.length(name),128n),namespace(String.split(name,'.')))
  +lower = String.to_lower(name)
  +blocked = Bool.or(String.starts_with(lower,"sk-"),
    P.has_marker(lower,[":","sk-ant-","sk-proj-","ghp_","gho_","github_pat_","xoxb-","xoxp-"]))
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

def reviewed_flag(program: String, flag: String) -> Bool:
  match program flag:
    case "npm" "--ignore-scripts": True{}
    case "npm" "--no-audit": True{}
    case "npm" "--no-fund": True{}
    case "cargo" "--locked": True{}
    case "cargo" "--release": True{}
    case "cargo" "--offline": True{}
    case "cargo" "--workspace": True{}
    case "cargo" "--all-features": True{}
    case "git" "--short": True{}
    case "git" "--branch": True{}
    case "git" "--stat": True{}
    case "git" "--oneline": True{}
    case _ _: False{}

def reviewed_flags(+program: String, flags: List<&2,String>) -> Bool:
  match flags:
    case []: True{}
    case flag <> rest: Bool.and(reviewed_flag(program,flag),reviewed_flags(program,rest))

def reviewed_runner(parts: List<&2,String>) -> Bool:
  match parts:
    case "" <> "home" <> user <> ".local" <> "bin" <> "t3-build" <> []:
      Bool.not(String.is_empty(tool_name(user)))
    case "t3-build" <> []: True{}
    case _: False{}

def reviewed_source_path(+path: String) -> Bool:
  +lower = String.to_lower(path)
  +blocked = P.has_marker(lower,["..","/.","secret","token","password","credential","ghp_","gho_","github_pat_","sk-","xoxb-","xoxp-"])
  +suffix = Bool.or(String.ends_with(lower,".txt"),Bool.or(String.ends_with(lower,".md"),
    Bool.or(String.ends_with(lower,".ts"),Bool.or(String.ends_with(lower,".bend"),String.ends_with(lower,".go")))))
  Bool.and(String.contains(path,"/"),Bool.and(Bool.not(String.starts_with(path,"/")),Bool.and(suffix,Bool.not(blocked))))

def reviewed_listing(words: List<&2,String>) -> Bool:
  match words:
    case program <> flag <> path <> []:
      Bool.and(String.eq(program,"nl"),Bool.and(String.eq(flag,"-ba"),reviewed_source_path(path)))
    case _: False{}

def reviewed_standard(words: List<&2,String>) -> Bool:
  match words:
    case runner <> "--" <> "npm" <> "ci" <> flags:
      Bool.and(reviewed_runner(String.split(runner,'/')),reviewed_flags("npm",flags))
    case +program <> action <> flags:
      Bool.and(permitted_action(program,action),reviewed_flags(program,flags))
    case _: False{}

def projected_shell(words: List<&2,String>, exact: String) -> String:
  +preview = shell_preview(words)
  +trimmed = Bool.and(Bool.not(String.is_empty(preview)),Bool.not(String.eq(preview,exact)))
  Bool.pick(String,trimmed,String.append(preview," [arguments omitted]"),preview)

def shell_input(+words: List<&2,String>, +exact: String) -> String:
  +reviewed = Bool.or(reviewed_standard(words),reviewed_listing(words))
  Bool.pick(String,Bool.and(Bool.not(String.is_empty(exact)),reviewed),exact,projected_shell(words,exact))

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

def add_tool_field(absent: Bool, key: String, value: String, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match absent:
    case True{}: tail
    case False{}: P.text_field(key,value) <> tail

def optional_tool_field(key: String, +value: String, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  add_tool_field(String.is_empty(value),key,value,tail)

def tool_fields(kind: String, details: ToolDetails, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match kind details:
    case "function_call" ToolDetails{raw,nested,command,exact,stdin,commandMatch}:
      +name = tool_name(raw)
      optional_tool_field("toolName",name,optional_tool_field("toolInput",tool_input(name,nested,command,exact,stdin),
        optional_tool_field("commandMatch",commandMatch,tail)))
    case _ _: tail
