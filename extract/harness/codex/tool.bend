import Base
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

import ../../readers/project.bend as P

type ShellDetails is Data:
  ShellDetails{words: List<&2,String>, exact: String, input: String}

type ToolDetails is Data:
  ToolDetails{name: String, nested: String, operations: String, shell: List<&2,ShellDetails>, stdin: String, commandMatch: String, waitRequest: String, waitResult: String, waitPhase: String, prTargets: String}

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

def private_shell(input: String) -> Bool:
  P.has_marker(String.to_lower(input),["--password","--passwd","--token","--secret","--api-key",
    "password=","passwd=","token=","secret=","api_key=","apikey=","authorization:","private key-----",
    "ghp_","gho_","github_pat_","sk-ant-","sk-proj-","xoxb-","xoxp-"])

def bounded_shell_detail(short: Bool, words: List<&2,String>, exact: String, +input: String) -> String:
  match short:
    case True{}: Bool.pick(String,Bool.not(private_shell(input)),input,shell_input(words,exact))
    case False{}: shell_input(words,exact)

def shell_detail(detail: ShellDetails) -> String:
  match detail:
    case ShellDetails{words,exact,+input}:
      bounded_shell_detail(Nat.is_le(String.length(input),1024n),words,exact,input)

def first_shell(details: List<&2,ShellDetails>) -> String:
  match details:
    case detail <> _: shell_detail(detail)
    case []: ""

def one_line(lines: List<&2,String>) -> String:
  match lines:
    case []: ""
    case line <> []: line
    case line <> rest: String.concat([line," ⏎ ",one_line(rest)])

def previews(details: List<&2,ShellDetails>) -> String:
  match details:
    case []: ""
    case detail <> rest:
      +preview = one_line(String.split(shell_detail(detail),'\n'))
      +text = Bool.pick(String,String.is_empty(preview),"[input redacted]",preview)
      String.concat(["\n",text,previews(rest)])

def multi_input(details: List<&2,ShellDetails>) -> String:
  match details:
    case []: ""
    case _:
      +input = String.append("exec_commands:",previews(details))
      Bool.pick(String,Nat.is_le(String.length(input),1024n),input,"")

def exec_input(nested: String, details: List<&2,ShellDetails>, stdin: String) -> String:
  match nested:
    case "apply_patch": "apply_patch (arguments omitted)"
    case "write_stdin": stdin_input(stdin)
    case "exec_command":
      +input = first_shell(details)
      String.append("exec_command: ",Bool.pick(String,String.is_empty(input),"[input redacted]",input))
    case _: multi_input(details)

def tool_input(name: String, nested: String, details: List<&2,ShellDetails>, stdin: String) -> String:
  match name:
    case "exec": exec_input(nested,details,stdin)
    case "functions.exec": exec_input(nested,details,stdin)
    case "exec_command": first_shell(details)
    case "functions.exec_command": first_shell(details)
    case "unified_exec.exec_command": first_shell(details)
    case "shell_command": first_shell(details)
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

def append_operation(name: String, tail: String) -> String:
  match name tail:
    case "" _: tail
    case _ "": name
    case _ _: String.concat([name,",",tail])

def operation_names(items: List<&2,String>) -> String:
  match items:
    case []: ""
    case value <> rest: append_operation(tool_name(value),operation_names(rest))

def preview_fields(explicit_pr: Bool, multiline_batch: Bool, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match explicit_pr multiline_batch:
    case True{} _: P.clock_field("toolInputRevision",3n) <> tail
    case False{} True{}: P.clock_field("toolInputRevision",1n) <> tail
    case False{} False{}: tail

# Use the existing revision-aware preview slot. The syntax decoder supplies
# only literal repository and PR identities from the entire observed wrapper.
def pr_projection(+targets: String, +fallback: String, mixed: Bool) -> String:
  +shared = String.contains(targets,",")
  +prefix = Bool.pick(String,mixed,
    Bool.pick(String,shared,"Shared PR targets and other work: ","PR target and other work: "),
    Bool.pick(String,shared,"Shared PR targets: ","PR target: "))
  +private = P.has_marker(String.to_lower(targets),["ghp_","gho_","github_pat_","sk-ant-","sk-proj-","xoxb-","xoxp-"])
  +detail = Bool.pick(String,String.is_empty(fallback),"",String.append("\n",fallback))
  +preview = String.concat([prefix,targets,detail])
  +valid = Bool.and(Bool.not(private),Bool.and(Bool.not(String.is_empty(targets)),Nat.is_le(String.length(preview),1038n)))
  Bool.pick(String,valid,preview,fallback)

def has_pr_preview(+preview: String) -> Bool:
  Bool.or(String.starts_with(preview,"PR target"),String.starts_with(preview,"Shared PR targets"))

def pr_preview(+targets: String, fallback: String) -> String:
  +mixed = String.ends_with(targets,"|")
  pr_projection(Bool.pick(String,mixed,String.take(targets,Nat.sub(String.length(targets),1n)),targets),fallback,mixed)

def tool_fields(kind: String, details: ToolDetails, tail: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match kind details:
    case "function_call" ToolDetails{raw,nested,operations,details,stdin,commandMatch,+request,_,_,+prs}:
      +name = tool_name(raw)
      +private_wrapper = Bool.or(String.starts_with(request,"ci-observer|"),String.eq(request,"command|dashboard/enablement/thread-trace-proof.sh"))
      +preview = Bool.pick(String,private_wrapper,"",pr_preview(prs,tool_input(name,nested,details,stdin)))
      +multiline_batch = Bool.and(String.starts_with(preview,"exec_commands:"),String.contains(preview," ⏎ "))
      fields = preview_fields(Bool.and(Bool.not(String.is_empty(prs)),has_pr_preview(preview)),multiline_batch,tail)
      optional_tool_field("toolName",name,optional_tool_field("toolInput",preview,
        optional_tool_field("nestedOperations",operation_names(String.split(operations,',')),
          optional_tool_field("commandMatch",commandMatch,optional_tool_field("waitRequest",request,fields)))))
    case "function_call_output" ToolDetails{_,_,_,_,_,_,_,result,phase,_}:
      optional_tool_field("waitResult",result,optional_tool_field("waitPhase",phase,tail))
    case _ _: tail
