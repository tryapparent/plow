import Base
import ./runtime/classify.bend as C
import ./runtime/harness/codex-wrapper.bend as Wrapper
import ./runtime/pair.bend as P
import ./runtime/json.bend as W
import ./activity-spans.bend as S
import ./thread-lifecycle.bend as Life

type Span is Data:
  Span{id: String, parent: String, name: String, source: String, evidenceId: String, status: String,
    start: Nat, end: Nat, url: String, toolName: String, toolInput: String, commandMatch: String, classification: String, activityClassification: String}

type Candidate is Data:
  Candidate{id: String, start: Nat, end: Nat, input: String, shell: Bool, fingerprint: String}

type Matches is Data:
  Matches{fingerprints: P.TextClaim, exact: P.TextClaim, feasible: P.TextClaim, opaque: Bool}

def codex_row(label: C.CodexLabel, id: String, parent: String, invocation: String, a: Nat, b: Nat,
    +tool: String, +input: String, +fingerprint: String, +operations: String) -> Span:
  match label:
    case C.CodexLabel{+name,classification}:
      +poll = Bool.or(String.eq(name,"Parallel process poll"),String.eq(name,"Wait for process output"))
      +activity = Bool.pick(String,poll,"process_wait",C.codex_activity(tool,input,fingerprint))
      +command = Bool.pick(String,String.eq(activity,"command_execution"),classification,"")
      +preview = Bool.pick(String,Bool.and(String.is_empty(input),W.named(operations)),String.append("Nested calls: ",operations),input)
      Span{id,parent,name,"codex_history",invocation,"",a,b,"",tool,preview,fingerprint,command,activity}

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

def script_call(+tool: String, +input: String, operations: String, request: String) -> C.CodexLabel:
  +leaf = C.tool_leaf(tool)
  +arguments = Bool.pick(String,String.eq(leaf,"exec"),String.drop(input,14n),input)
  +path = C.timed_script(String.split(command(arguments),' '))
  +known = Bool.and(shell(leaf,input),W.named(path))
  Bool.pick(C.CodexLabel,known,C.CodexLabel{String.append("bash ",path),C.script_category(path)},Wrapper.trace_call(tool,input,operations,request))

def run_end(status: String, start: Nat, end: Nat, seen: Nat, cutoff: Nat) -> Nat:
  match status end:
    case "running" 0n: Life.observed_prefix(start,seen,cutoff)
    case _ end: end

def parent_for(rows: List<&2,S.Evidence>, +a: Nat, +b: Nat, +cutoff: Nat, +prior: P.TextClaim) -> String:
  match rows:
    case []: P.text_value(prior)
    case S.Evidence{_,_,_,_,run,_,_,status,_,seen,_,_,+start,reported,_,_,_,_,_,_} <> rest:
      +end = run_end(status,start,reported,seen,cutoff)
      +contains = Bool.and(S.valid(start,end),Bool.and(Nat.is_le(start,a),Nat.is_le(b,end)))
      parent_for(rest,a,b,cutoff,Bool.pick(P.TextClaim,contains,P.text_claim(prior,String.append("run:",run)),prior))

def codex_command(+id: String, invocation: String, +a: Nat, +b: Nat, +tool: String, +input: String, outline: String,
    fingerprint: String, +operations: String, request: String, rows: List<&2,S.Evidence>, cutoff: Nat) -> Span:
  +label = Bool.pick(C.CodexLabel,W.named(outline),C.CodexLabel{"Compound shell invocation",""},
    script_call(tool,input,operations,request))
  codex_row(label,id,parent_for(rows,a,b,cutoff,P.Absent{}),invocation,a,b,tool,input,fingerprint,operations)

def opaque(+tool: String, +input: String) -> Bool:
  +missing = Bool.or(String.is_empty(input),Bool.or(String.starts_with(input,"Nested calls: "),String.starts_with(input,"Wrapper details: ")))
  Bool.or(String.is_empty(tool),Bool.and(String.eq(tool,"exec"),missing))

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
