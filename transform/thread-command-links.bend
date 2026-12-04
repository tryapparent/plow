import Base
import ./runtime/classify.bend as C
import ./runtime/pair.bend as P
import ./runtime/json.bend as W

type Span is Data:
  Span{id: String, parent: String, name: String, source: String, evidenceId: String, status: String,
    start: Nat, end: Nat, url: String, toolName: String, toolInput: String, commandMatch: String, classification: String, activityClassification: String}

type Candidate is Data:
  Candidate{id: String, start: Nat, end: Nat, input: String, shell: Bool, fingerprint: String}

type Matches is Data:
  Matches{fingerprints: P.TextClaim, exact: P.TextClaim, feasible: P.TextClaim, opaque: Bool}

def codex_row(label: C.CodexLabel, id: String, parent: String, invocation: String, a: Nat, b: Nat,
    +tool: String, +input: String, +fingerprint: String) -> Span:
  match label:
    case C.CodexLabel{name,classification}:
      +activity = C.codex_activity(tool,input,fingerprint)
      +command = Bool.pick(String,String.eq(activity,"command_execution"),classification,"")
      Span{id,parent,name,"codex_history",invocation,"",a,b,"",tool,input,fingerprint,command,activity}

def retained(+input: String) -> String:
  +omitted = Bool.or(String.contains(input,"[arguments omitted]"),
    String.contains(String.to_lower(input),"[redact"))
  Bool.pick(String,omitted,"",input)

def unwrap(+input: String, opener: String, quote: String) -> String:
  +wrapped = Bool.and(String.starts_with(input,opener),String.ends_with(input,quote))
  Bool.pick(String,wrapped,String.take(String.drop(input,15n),Nat.sub(String.length(input),16n)),input)

def command(input: String) -> String:
  unwrap(unwrap(retained(input),"/bin/bash -lc \"","\""),"/bin/bash -lc '","'")

def shell(+tool: String, input: String) -> Bool:
  Bool.or(Bool.or(String.eq(tool,"exec_command"),String.eq(tool,"shell_command")),
    Bool.and(String.eq(tool,"exec"),String.starts_with(input,"exec_command: ")))

def shell_operation(program: String, verb: String) -> String:
  match program verb:
    case "git" "ls-remote": "Git remote refs"
    case "git" "add": "Git staging"
    case "git" "merge": "Git merge"
    case "git" "checkout": "Git checkout"
    case "git" "switch": "Git checkout"
    case "git" "worktree": "Git worktree"
    case "jq" _: "jq processing"
    case "python3" _: "Python command"
    case "python" _: "Python command"
    case "date" _: "Date command"
    case "systemctl" _: "System service operation"
    case "curl" _: "curl command"
    case _ _: ""

def shell_display(parts: List<&2,String>, label: String, +classification: String) -> C.CodexLabel:
  match parts:
    case +program <> words:
      +operation = shell_operation(program,C.action(program,words))
      C.call_label(W.prefer(operation,classification),label)
    case []: C.CodexLabel{label,classification}

def wrapped_display(+input: String, fallback: C.CodexLabel) -> C.CodexLabel:
  match input:
    case "": C.CodexLabel{"Tool wrapper · details unavailable",""}
    case "apply_patch (arguments omitted)": C.CodexLabel{"File editing","File editing"}
    case _:
      Bool.pick(C.CodexLabel,String.starts_with(input,"exec_commands:"),C.CodexLabel{"Shell command batch",""},
        Bool.pick(C.CodexLabel,String.starts_with(input,"Wrapper details: "),C.CodexLabel{String.drop(input,17n),""},fallback))

def tool_display(leaf: String, input: String, fallback: C.CodexLabel) -> C.CodexLabel:
  match leaf:
    case "exec": wrapped_display(input,fallback)
    case "wait_agent": C.CodexLabel{"Wait for agent update",""}
    case _: fallback

def operation_label(leaf: String, +input: String, arguments: String, fallback: C.CodexLabel) -> C.CodexLabel:
  match fallback:
    case C.CodexLabel{"Shell command",""}:
      shell_display(String.split(arguments,' '),Bool.pick(String,String.contains(input,"\n"),"Shell script","Shell command"),"")
    case C.CodexLabel{"Other Git command",classification}:
      shell_display(String.split(arguments,' '),"Other Git command",classification)
    case _: tool_display(leaf,input,fallback)

def script_call(+tool: String, +input: String) -> C.CodexLabel:
  +leaf = C.tool_leaf(tool)
  +arguments = Bool.pick(String,String.eq(leaf,"exec"),String.drop(input,14n),input)
  +path = C.timed_script(String.split(command(arguments),' '))
  +known = Bool.and(shell(leaf,input),W.named(path))
  Bool.pick(C.CodexLabel,known,C.CodexLabel{String.append("bash ",path),C.script_category(path)},operation_label(leaf,input,arguments,C.codex_call(tool,input)))

def opaque(+tool: String, +input: String) -> Bool:
  Bool.or(String.is_empty(tool),Bool.and(String.eq(tool,"exec"),
    Bool.or(String.is_empty(input),String.starts_with(input,"Wrapper details: "))))

def hex(text: String) -> Bool:
  match text:
    case SNil{}: True{}
    case SCon{c,tail}:
      +n = Char.to_u32(c)
      +digit = Bool.and(U32.is_ge(n,48),U32.is_le(n,57))
      +letter = Bool.and(U32.is_ge(n,97),U32.is_le(n,102))
      Bool.and(Bool.or(digit,letter),hex(tail))

def valid_fingerprint(+value: String) -> Bool:
  Bool.and(Nat.is_eq(String.length(value),64n),hex(value))

def has_fingerprint(values: List<&2,String>, +value: String) -> Bool:
  match values:
    case []: False{}
    case item <> rest: Bool.or(String.eq(item,value),has_fingerprint(rest,value))

def append(found: Map<&2,List<&2,Candidate>> & List<&2,Candidate>, run: String, entry: Candidate) -> Map<&2,List<&2,Candidate>>:
  match found:
    case (table, candidates): Map.set(&2,List<&2,Candidate>,table,run,entry <> candidates)

def index_calls(spans: List<&2,Span>, +out: Map<&2,List<&2,Candidate>>) -> Map<&2,List<&2,Candidate>>:
  match spans:
    case []: out
    case Span{id,+parent,_,"codex_history",_,_,a,b,_,tool,+input,+fingerprint,_,_} <> rest:
      +leaf = C.tool_leaf(tool)
      +is_shell = shell(leaf,input)
      +eligible = Bool.and(W.named(parent),Bool.or(W.named(fingerprint),Bool.or(is_shell,opaque(leaf,input))))
      +arguments = Bool.pick(String,String.eq(leaf,"exec"),String.drop(input,14n),input)
      +entry : Candidate = Candidate{id,a,b,command(arguments),is_shell,fingerprint}
      index_calls(rest,Bool.pick(Map<&2,List<&2,Candidate>>,eligible,
        append(Map.get(List<&2,Candidate>,[],out,parent),parent,entry),out))
    case _ <> rest: index_calls(rest,out)

def consider(+id: String, +input: String, +actual: String, is_shell: Bool, found: Matches) -> Matches:
  match is_shell found:
    case False{} Matches{strong,exact,feasible,_}: Matches{strong,exact,feasible,True{}}
    case True{} Matches{strong,+exact,+feasible,uncertain}:
      +unknown = Bool.or(String.is_empty(input),String.is_empty(actual))
      +equal = String.eq(input,actual)
      Matches{strong,Bool.pick(P.TextClaim,Bool.and(equal,Bool.not(unknown)),P.text_claim(exact,id),exact),
        Bool.pick(P.TextClaim,Bool.or(unknown,equal),P.text_claim(feasible,id),feasible),uncertain}

def strong_match(id: String, found: Matches) -> Matches:
  match found:
    case Matches{strong,exact,feasible,uncertain}: Matches{P.text_claim(strong,id),exact,feasible,uncertain}

def match_call(candidates: List<&2,Candidate>, +a: Nat, +b: Nat, +input: String, +fingerprint: String, +found: Matches) -> Matches:
  match candidates:
    case []: found
    case Candidate{+id,c,+d,command_input,is_shell,+other} <> rest:
      +starts_inside = Bool.and(Nat.is_le(c,a),Nat.is_lt(a,d))
      +both = Bool.and(W.named(fingerprint),W.named(other))
      +disputed = Bool.or(String.eq(fingerprint,"!"),String.eq(other,"!"))
      +strong = Bool.and(starts_inside,Bool.and(valid_fingerprint(fingerprint),has_fingerprint(String.split(other,','),fingerprint)))
      +legacy = Bool.and(Bool.and(starts_inside,Nat.is_le(b,d)),Bool.not(Bool.or(both,disputed)))
      +next = Bool.pick(Matches,strong,strong_match(id,found),
        Bool.pick(Matches,legacy,consider(id,command_input,input,is_shell,found),found))
      match_call(rest,a,b,input,fingerprint,next)

def parent(found: Matches, fallback: String) -> String:
  match found:
    case Matches{P.AssertedText{value},_,_,_}: value
    case Matches{P.Absent{},P.AssertedText{value},_,_}: value
    case Matches{P.Absent{},P.Absent{},P.AssertedText{value},False{}}: value
    case _: fallback

def link_parent(found: Map<&2,List<&2,Candidate>> & List<&2,Candidate>, span: Span) -> Map<&2,List<&2,Candidate>> & Span:
  match found span:
    case Tuple{table,candidates} Span{id,run,name,source,evidence,status,+a,+b,url,tool,+input,+fingerprint,classification,activity}:
      +linked = parent(match_call(candidates,a,b,command(input),fingerprint,
        Matches{P.Absent{},P.Absent{},P.Absent{},False{}}),run)
      (table,Span{id,linked,name,source,evidence,status,a,b,url,tool,input,fingerprint,classification,activity})

def command_span(+span: Span, +calls: Map<&2,List<&2,Candidate>>) -> Map<&2,List<&2,Candidate>> & Span:
  match span:
    case Span{+id,run,_,"t3_history",_,_,_,_,_,_,_,_,_,_}:
      Bool.pick(Map<&2,List<&2,Candidate>> & Span,String.starts_with(id,"operation:"),
        link_parent(Map.get(List<&2,Candidate>,[],calls,run),span),(calls,span))
    case _: (calls,span)

def collect_span(next: Map<&2,List<&2,Candidate>> & Span, out: List<&2,Span>) -> Map<&2,List<&2,Candidate>> & List<&2,Span>:
  match next:
    case (table, span): (table,span <> out)

def reparent(spans: List<&2,Span>, progress: Map<&2,List<&2,Candidate>> & List<&2,Span>) -> List<&2,Span>:
  match spans progress:
    case [] Tuple{_,out}: List.reverse(&2,Span,out)
    case span <> rest Tuple{calls,out}: reparent(rest,collect_span(command_span(span,calls),out))

def link(+spans: List<&2,Span>) -> List<&2,Span>:
  reparent(spans,(index_calls(spans,Map.new(&2,List<&2,Candidate>)),[]))
