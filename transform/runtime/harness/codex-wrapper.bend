import Base
import ../classify.bend as C

def wrapper_preview(+input: String, request: String) -> C.CodexLabel:
  +parallel = String.starts_with(request,"parallel|")
  Bool.pick(C.CodexLabel,Bool.or(parallel,String.starts_with(input,"exec_commands:")),
    C.CodexLabel{Bool.pick(String,parallel,"Parallel shell commands","Shell command batch"),""},
    Bool.pick(C.CodexLabel,String.eq(input,"apply_patch (arguments omitted)"),C.CodexLabel{"File editing","File editing"},
      C.exec_call(input,"Wrapper action unknown")))

def same_operation(items: List<&2,String>, +name: String) -> Bool:
  match items:
    case []: True{}
    case item <> rest: Bool.and(String.eq(item,name),same_operation(rest,name))

def poll_batch(rest: List<&2,String>) -> C.CodexLabel:
  match rest:
    case []: C.CodexLabel{"Wait for process output",""}
    case _: C.CodexLabel{"Parallel process poll",""}

def named_nested(uniform: Bool, name: String, rest: List<&2,String>, +input: String, request: String) -> C.CodexLabel:
  match uniform name:
    case False{} _: C.CodexLabel{"Mixed tool batch",""}
    case True{} "empty_process_poll": poll_batch(rest)
    case True{} "exec_command": wrapper_preview(input,request)
    case True{} +other:
      +label = Bool.pick(String,String.starts_with(input,"Wrapper details: "),String.drop(input,17n),other)
      C.call_label(C.tool_category("",other),label)

def nested_call(items: List<&2,String>, +input: String, request: String) -> C.CodexLabel:
  match items:
    case []: wrapper_preview(input,request)
    case "" <> []: wrapper_preview(input,request)
    case +name <> +rest:
      +shell = Bool.or(String.starts_with(input,"exec_command: "),String.starts_with(input,"exec_commands:"))
      named_nested(Bool.and(same_operation(rest,name),Bool.not(shell)),name,rest,input,request)

def trace_call(+tool: String, +input: String, operations: String, request: String) -> C.CodexLabel:
  +other_work = Bool.or(String.starts_with(input,"PR target and other work: "),String.starts_with(input,"Shared PR targets and other work: "))
  Bool.pick(C.CodexLabel,String.eq(C.tool_leaf(tool),"exec"),
    Bool.pick(C.CodexLabel,other_work,C.CodexLabel{"Mixed tool batch",""},nested_call(String.split(operations,','),input,request)),
    C.codex_call(tool,input))

