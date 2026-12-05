import Base
import ./json.bend as Wire

type Command is Data:
  Command{category: String, executed: Bool}

type Syntax is Data:
  Syntax{group: String, commands: List<&2, Command>}

type LexicalCommand is Data:
  LexicalCommand{program: String, action: String, category: String}

def plan_parts(commands: List<&2,Command>, +parts: List<&2,String>) -> String:
  match commands:
    case []: String.concat(List.reverse(&2,String,parts))
    case Command{label,executed} <> rest:
      +key = Wire.key(label,Bool.pick(String,executed,"1","0"))
      plan_parts(rest,key <> parts)

def syntax_key(syntax: Syntax) -> String:
  match syntax:
    case Syntax{group,commands}: plan_parts(commands,[Wire.key_part(group)])

def rust_category(action: String) -> String:
  match action:
    case "build": "Rust build"
    case "check": "Rust check"
    case "test": "Rust test"
    case "clippy": "Rust lint"
    case _: "Other Rust command"

def git_category(action: String) -> String:
  match action:
    case "push": "Git push"
    case "fetch": "Git fetch"
    case "commit": "Git commit"
    case "status": "Git inspection"
    case "log": "Git inspection"
    case "diff": "Git inspection"
    case "show": "Git inspection"
    case "rev-parse": "Git inspection"
    case "ls-remote": "Git remote refs"
    case "add": "Git staging"
    case "merge": "Git merge"
    case "checkout": "Git checkout"
    case "switch": "Git checkout"
    case "worktree": "Git worktree"
    case _: "Other Git command"

def sed_edit(+flag: String) -> Bool:
  Bool.or(String.starts_with(flag,"-i"),Bool.or(String.eq(flag,"--in-place"),String.starts_with(flag,"--in-place=")))

def category(program: String, +action: String) -> String:
  match program:
    case "cargo": rust_category(action)
    case "git": git_category(action)
    case "gh":
      Bool.pick(String, String.eq(action, "pr"), "GitHub PR operation",
        Bool.pick(String, String.eq(action, "run"), "GitHub Actions operation", "GitHub operation"))
    case "node": Bool.pick(String, String.eq(action, "--test"), "JavaScript test", "JavaScript command")
    case "npm":
      Bool.pick(String, Bool.or(String.eq(action, "test"), String.eq(action, "run test")), "JavaScript test",
        Bool.pick(String, String.eq(action, "ci"), "Install dependencies", "Package command"))
    case "docker": "Container operation"
    case "jq": "jq processing"
    case "python3": "Python command"
    case "python": "Python command"
    case "date": "Date command"
    case "systemctl": "System service operation"
    case "curl": "curl command"
    case "t3-build": "Build runner"
    case "mkdir": "File preparation"
    case "mktemp": "File preparation"
    case "echo": "Shell output"
    case "printf": "Shell output"
    case "test": "Shell check"
    case "rg": "File inspection"
    case "cat": "File inspection"
    case "nl": "File inspection"
    case "ls": "File inspection"
    case "tail": "File inspection"
    case "sed": Bool.pick(String,sed_edit(action),"File editing","File inspection")
    case _: ""

def verifier_category(+action: String) -> String:
  Bool.pick(String,String.eq(action,"platform/enablement/grafana.sh"),"Grafana integration",
    Bool.pick(String,String.eq(action,"platform/enablement/verify.sh"),"Platform verification",""))

type ReviewedScript is Data:
  ReviewedScript{path: String, label: String}

def script_lookup(+path: String, candidates: List<&2,ReviewedScript>) -> String:
  match candidates:
    case []: verifier_category(path)
    case ReviewedScript{candidate,label} <> rest:
      Bool.pick(String,String.eq(path,candidate),label,script_lookup(path,rest))

def script_category(path: String) -> String:
  script_lookup(path,[
    ReviewedScript{"platform/enablement/verification/telemetry.sh","Telemetry verification"},
    ReviewedScript{"dashboard/enablement/verify.sh","Dashboard verification"},
    ReviewedScript{"extract/enablement/verify.sh","Extract verification"},
    ReviewedScript{"load/enablement/verify.sh","Load verification"},
    ReviewedScript{"public/enablement/verify.sh","Public verification"},
    ReviewedScript{"transform/enablement/verify.sh","Transform verification"}])

def script_command(words: List<&2,String>) -> String:
  match words:
    case "bash" <> +path <> "--etl" <> []: Bool.pick(String,String.eq(path,"platform/enablement/verify.sh"),path,"")
    case "bash" <> +path <> []: Bool.pick(String,Wire.named(script_category(path)),path,"")
    case _: ""

def timed_script(words: List<&2,String>) -> String:
  match words:
    case "time" <> rest: script_command(rest)
    case _: script_command(words)

def ci_category(repo: String, +program: String, +action: String) -> String:
  +scoped = Bool.and(String.eq(repo,"tryapparent/plow"),String.eq(program,"bash"))
  Bool.pick(String,scoped,script_category(action),category(program,action))

def first(args: List<&2, String>) -> String:
  match args:
    case value <> _: value
    case []: ""

def action(program: String, +words: List<&2, String>) -> String:
  match program words:
    case "cargo" +head <> rest: Bool.pick(String, String.starts_with(head, "+"), first(rest), head)
    case "git" "-C" <> _ <> rest: action("git", rest)
    case "git" "-c" <> _ <> rest: action("git", rest)
    case "git" "--git-dir" <> _ <> rest: action("git", rest)
    case "git" "--work-tree" <> _ <> rest: action("git", rest)
    case "npm" "run" <> "test" <> _: "run test"
    case "sed" "-E" <> rest: action("sed",rest)
    case "sed" "-r" <> rest: action("sed",rest)
    case "sed" "-n" <> rest: action("sed",rest)
    case "sed" "-s" <> rest: action("sed",rest)
    case _ _: first(words)

def words(items: List<&2, Wire.Value>, +output: List<&2, String>) -> List<&2, String>:
  match items:
    case []: List.reverse(&2, String, output)
    case item <> rest: words(rest, Wire.text(item) <> output)

def structured(items: List<&2, Wire.Value>, +output: List<&2, Command>) -> List<&2, Command>:
  match items:
    case []: List.reverse(&2, Command, output)
    case +item <> rest:
      +program = Wire.field(item, "program")
      +args = words(Wire.rows(Wire.at(item, "args")), [])
      structured(rest, Command{category(program, action(program, args)), Wire.flag(item, "executed")} <> output)

def index_matches(expected: Maybe<&2, Nat>, index: Nat) -> Bool:
  match expected:
    case Some{value}: Nat.is_eq(value, index)
    case None{}: False{}

def index_is(row: Wire.Value, field: String, index: Nat) -> Bool:
  index_matches(Wire.clock(row, field), index)

def lexical_words(nodes: List<&2, Wire.Value>, +command: Nat, +name: Nat, +program: String, +words: List<&2, String>,
    +index: Nat) -> LexicalCommand:
  match nodes:
    case []:
      +verb = action(program, List.reverse(&2, String, words))
      LexicalCommand{program,verb,category(program,verb)}
    case +node <> rest:
      +node_type = Wire.field(node, "type")
      +parent_name = index_is(node, "parent", name)
      +parent_command = index_is(node, "parent", command)
      +is_name = Bool.and(parent_command, String.eq(node_type, "command_name"))
      +word = String.eq(node_type, "word")
      +literal = Wire.field(node, "text")
      +next_name = Bool.pick(Nat, is_name, index, name)
      +next_program = Bool.pick(String, Bool.and(parent_name, word), literal, program)
      +argument = Bool.and(parent_command, Bool.and(Wire.flag(node, "named"), Bool.not(is_name)))
      +value = Bool.pick(String, word, literal, "")
      +next = Bool.pick(List<&2, String>, argument, value <> words, words)
      lexical_words(rest, command, next_name, next_program, next, Nat.add(index, 1n))

def lexical_command(nodes: List<&2, Wire.Value>, +index: Nat) -> LexicalCommand:
  lexical_words(nodes, index, 4294967295n, "", [], Nat.add(index, 1n))

def lexical_category(command: LexicalCommand) -> String:
  match command:
    case LexicalCommand{_, _, label}: label

def single_category(nodes: List<&2, Wire.Value>, index: Nat) -> String:
  lexical_category(lexical_command(nodes,index))

def lexical_label(collect: Bool, nodes: List<&2, Wire.Value>, index: Nat, found: String) -> String:
  match collect:
    case True{}: single_category(nodes, index)
    case False{}: found

def lexical_result(direct: Nat, compound: Bool, found: String) -> Syntax:
  match direct compound:
    case _ True{}: Syntax{"unknown", []}
    case 0n False{}: Syntax{"", []}
    case 1n False{}: Syntax{"single", [Command{found, False{}}]}
    case _ False{}: Syntax{"unknown", []}

def lexical(nodes: List<&2, Wire.Value>, +index: Nat, +found: String, +direct: Nat, +compound: Bool) -> Syntax:
  match nodes:
    case []: lexical_result(direct, compound, found)
    case +node <> +rest:
      +node_type = Wire.field(node, "type")
      +top = Bool.and(index_is(node, "parent", 0n), Wire.flag(node, "named"))
      +command = Bool.and(top, String.eq(node_type, "command"))
      +complex = Bool.and(top, Bool.not(Bool.or(command, String.eq(node_type, "comment"))))
      +next = Nat.add(direct, Bool.pick(Nat, command, 1n, 0n))
      +collect = Bool.and(command, Nat.is_eq(direct, 0n))
      +label = lexical_label(collect, rest, index, found)
      lexical(rest, Nat.add(index, 1n), label, next, Bool.or(compound, complex))

def syntax_kind(language: String, error: Bool, +value: Wire.Value) -> Syntax:
  match language error:
    case "bash" False{}: lexical(Wire.rows(Wire.at(value, "nodes")), 0n, "", 0n, False{})
    case "" False{}: Syntax{Wire.field(value, "group"), structured(Wire.rows(Wire.at(value, "commands")), [])}
    case _ _: Syntax{"", []}

def syntax(+value: Wire.Value) -> Syntax:
  syntax_kind(Wire.field(value, "language"), Wire.flag(value, "hasError"), value)

def action_category(kind: String) -> String:
  match kind:
    case "read": "File inspection"
    case "search": "File inspection"
    case "listFiles": "File inspection"
    case _: ""

def all_actions(actions: List<&2, Wire.Value>, +valid: Bool) -> Bool:
  match actions:
    case []: valid
    case item <> rest: all_actions(rest, Bool.and(valid, Wire.named(action_category(Wire.field(item, "type")))))

def action_categories(actions: List<&2, Wire.Value>) -> String:
  match actions:
    case []: ""
    case _: Bool.pick(String, all_actions(actions, True{}), "File inspection", "")

def tool_category(label: String, tool: String) -> String:
  match label tool:
    case "" "apply_patch": "File editing"
    case "" "web_search": "Web search"
    case "" "web.run": "Web search"
    case "" "view_image": "Image inspection"
    case other _: other

def projected_command(words: List<&2, String>, fallback: String) -> String:
  match words:
    case +program <> args: Wire.prefer(category(program, action(program, args)), fallback)
    case []: fallback

def shell_call(+input: String, fallback: String) -> String:
  projected_command(String.split(input, ' '), fallback)

def process_io(+input: String, fallback: String) -> String:
  Bool.pick(String, String.eq(input, "write_stdin (empty input)"), "Wait for process output",
    Bool.pick(String, String.eq(input, "write_stdin (input redacted)"), "Write to process input", fallback))

type CodexLabel is Data:
  CodexLabel{name: String, classification: String}

def call_label(+classification: String, fallback: String) -> CodexLabel:
  CodexLabel{Wire.prefer(classification,fallback),classification}

def shell_label(+input: String) -> CodexLabel:
  call_label(shell_call(input,""),Bool.pick(String,String.contains(input,"\n"),"Shell script","Shell command"))

def wrapper_label(+input: String, fallback: String) -> String:
  Bool.pick(String,String.starts_with(input,"exec_commands:"),"Shell command batch",
    Bool.pick(String,String.starts_with(input,"Wrapper details: "),String.drop(input,17n),
      Bool.pick(String,String.is_empty(input),"Tool wrapper · details unavailable",fallback)))

def exec_call(+input: String, fallback: String) -> CodexLabel:
  Bool.pick(CodexLabel, String.starts_with(input, "exec_command: "),
    shell_label(String.drop(input, 14n)),
    call_label(process_io(input, ""), wrapper_label(input,fallback)))

def codex_label(shell: Bool, stdin: Bool, wrapper: Bool, +input: String, leaf: String, +fallback: String) -> CodexLabel:
  match shell stdin wrapper:
    case True{} _ _: shell_label(input)
    case _ True{} _: call_label(process_io(input, ""), "Process input/output")
    case _ _ True{}: exec_call(input, fallback)
    case _ _ _: call_label(tool_category("",leaf), fallback)

def tool_leaf(+tool: String) -> String:
  Bool.pick(String, String.starts_with(tool, "functions."), String.drop(tool, 10n),
    Bool.pick(String, String.starts_with(tool, "unified_exec."), String.drop(tool, 13n), tool))

def codex_call(+tool: String, input: String) -> CodexLabel:
  +leaf = tool_leaf(tool)
  +shell = Bool.or(String.eq(leaf, "exec_command"), String.eq(leaf, "shell_command"))
  +stdin = String.eq(leaf, "write_stdin")
  +wrapper = String.eq(leaf, "exec")
  +fallback = Bool.pick(String,String.eq(leaf,"wait_agent"),"Wait for agent update",Wire.prefer(tool,"Codex tool call"))
  codex_label(shell,stdin,wrapper,input,leaf,fallback)

def codex_activity(tool: String, +input: String, +fingerprint: String) -> String:
  +leaf = tool_leaf(tool)
  +shell = Bool.or(String.eq(leaf,"exec_command"),String.eq(leaf,"shell_command"))
  +preview = Bool.or(String.starts_with(input,"exec_command: "),String.starts_with(input,"exec_commands:"))
  +matched = Bool.and(Wire.named(fingerprint),Bool.not(String.eq(fingerprint,"!")))
  +wrapped = Bool.and(String.eq(leaf,"exec"),Bool.or(preview,matched))
  +wait = Bool.or(String.eq(leaf,"wait"),String.eq(input,"write_stdin (empty input)"))
  Bool.pick(String,Bool.or(shell,wrapped),"command_execution",Bool.pick(String,wait,"process_wait","tool_call"))

def receipt_category(tool: String, actions: List<&2, Wire.Value>) -> String:
  tool_category(action_categories(actions), tool)

def classified(facts: Syntax, fallback: String) -> String:
  match facts:
    case Syntax{"single", Command{label, _} <> []}: Wire.prefer(label, fallback)
    case Syntax{"parallel", _}: "Compound shell invocation"
    case Syntax{"sequential", _}: "Compound shell invocation"
    case Syntax{"unknown", _}: "Compound shell invocation"
    case _: fallback
