import Base
import ./classify.bend as C
import ./json.bend as W

type CommandPart is Data:
  CommandPart{input: String, program: String, action: String, category: String}

type CommandStage is Data:
  CommandStage{parts: List<&2,CommandPart>}

type CommandPlan is Data:
  CommandPlan{stages: List<&2,CommandStage>}

type Scan is Data:
  Scan{pipeline: Nat, parts: List<&2,CommandPart>, stages: List<&2,CommandStage>, remaining: Nat}

def flush(parts: List<&2,CommandPart>, stages: List<&2,CommandStage>) -> List<&2,CommandStage>:
  match parts:
    case []: stages
    case _: CommandStage{List.reverse(&2,CommandPart,parts)} <> stages

def checked_part(+input: String, command: C.LexicalCommand) -> Maybe<&2,CommandPart>:
  match command:
    case C.LexicalCommand{+program,action,category}:
      +valid = Bool.and(Bool.and(W.named(input),W.named(program)),
        Bool.and(Nat.is_le(String.length(input),512n),Nat.is_le(String.length(program),64n)))
      Bool.pick(Maybe<&2,CommandPart>,valid,Some{CommandPart{input,program,action,category}},None{})

def accepted(kind: String, node: W.Value, rest: List<&2,W.Value>, index: Nat) -> Maybe<&2,CommandPart>:
  match kind:
    case "command": checked_part(W.field(node,"text"),C.lexical_command(rest,index))
    case _: None{}

def state_for(root: Bool, index: Nat, kind: String, part: Maybe<&2,CommandPart>, state: Scan) -> Maybe<&2,Scan>:
  match root kind part state:
    case _ "command" Some{value} Scan{_,_,_,0n}: None{}
    case True{} "command" Some{value} Scan{_,parts,stages,remaining}:
      Some{Scan{0n,[],CommandStage{[value]} <> flush(parts,stages),Nat.sub(remaining,1n)}}
    case False{} "command" Some{value} Scan{pipeline,parts,stages,remaining}:
      Some{Scan{pipeline,value <> parts,stages,Nat.sub(remaining,1n)}}
    case True{} "pipeline" _ Scan{_,parts,stages,remaining}:
      Some{Scan{index,[],flush(parts,stages),remaining}}
    case True{} ";" _ _: Some{state}
    case False{} "|" _ _: Some{state}
    case False{} "|&" _ _: Some{state}
    case _ "comment" _ _: Some{state}
    case _ _ _ _: None{}

def unsafe_nested(kind: String) -> Bool:
  match kind:
    case "command_substitution": True{}
    case "process_substitution": True{}
    case _: False{}

def advance_kind(+root: Bool, member: Bool, unsafe: Bool, +kind: String, node: W.Value,
    rest: List<&2,W.Value>, +index: Nat, state: Scan) -> Maybe<&2,Scan>:
  match root member unsafe:
    case _ _ True{}: None{}
    case False{} False{} _: Some{state}
    case _ _ _: state_for(root,index,kind,accepted(kind,node,rest,index),state)

def advance(+node: W.Value, rest: List<&2,W.Value>, index: Nat, +pipeline: Nat, state: Scan) -> Maybe<&2,Scan>:
  +kind = W.field(node,"type")
  +root = C.index_is(node,"parent",0n)
  +member = Bool.and(Nat.is_gt(pipeline,0n),C.index_is(node,"parent",pipeline))
  advance_kind(root,member,unsafe_nested(kind),kind,node,rest,index,state)

def scan(nodes: List<&2,W.Value>, +index: Nat, state: Maybe<&2,Scan>) -> CommandPlan:
  match nodes state:
    case _ None{}: CommandPlan{[]}
    case [] Some{Scan{_,parts,stages,_}}: CommandPlan{List.reverse(&2,CommandStage,flush(parts,stages))}
    case node <> +rest Some{+current}:
      match current:
        case Scan{pipeline,_,_,_}:
          scan(rest,Nat.add(index,1n),advance(node,rest,index,pipeline,current))

def program(kind: String, nodes: List<&2,W.Value>) -> CommandPlan:
  match kind:
    case "program": scan(nodes,1n,Some{Scan{0n,[],[],24n}})
    case _: CommandPlan{[]}

def from_bash(nodes: List<&2,W.Value>) -> CommandPlan:
  match nodes:
    case []: CommandPlan{[]}
    case root <> rest: program(W.field(root,"type"),rest)

def plan_for(language: String, error: Bool, facts: W.Value) -> CommandPlan:
  match language error:
    case "bash" False{}: from_bash(W.rows(W.at(facts,"nodes")))
    case _ _: CommandPlan{[]}

def command_plan(+facts: W.Value) -> CommandPlan:
  plan_for(W.field(facts,"language"),W.flag(facts,"hasError"),facts)

def pipe_inputs(parts: List<&2,CommandPart>) -> String:
  match parts:
    case []: ""
    case CommandPart{input,_,_,_} <> []: input
    case CommandPart{input,_,_,_} <> rest: String.concat([input," → ",pipe_inputs(rest)])

def stage_lines(stages: List<&2,CommandStage>, +number: Nat, separator: String) -> List<&2,String>:
  match stages:
    case []: []
    case CommandStage{parts} <> rest:
      String.concat([separator,Nat.show(number),". ",pipe_inputs(parts)]) <> stage_lines(rest,Nat.add(number,1n),"\n")

def outline(plan: CommandPlan) -> String:
  match plan:
    case CommandPlan{[]}: ""
    case CommandPlan{CommandStage{_ <> []} <> []}: ""
    case CommandPlan{stages}: String.concat(stage_lines(stages,1n,""))

def executable(value: String) -> Bool:
  match value:
    case SNil{}: True{}
    case SCon{char,tail}:
      +n = Char.to_u32(char)
      +letter = Bool.and(U32.is_ge(n,97),U32.is_le(n,122))
      +digit = Bool.and(U32.is_ge(n,48),U32.is_le(n,57))
      +punctuation = Bool.or(U32.is_eq(n,45),U32.is_eq(n,95))
      Bool.and(Bool.or(Bool.or(letter,digit),punctuation),executable(tail))

def verb(+program: String, +action: String, approved: Bool) -> String:
  Bool.pick(String,approved,String.concat([program," ",action]),program)

def docker_verb(action: String) -> Bool:
  match action:
    case "build": True{}
    case "buildx": True{}
    case "compose": True{}
    case "inspect": True{}
    case "logs": True{}
    case "ps": True{}
    case "pull": True{}
    case "run": True{}
    case _: False{}

def action_label(+group: String, action: String) -> String:
  match action:
    case "list": String.append(group," list")
    case "view": String.append(group," view")
    case "watch": String.append(group," watch")
    case "checks": String.append(group," checks")
    case "diff": String.append(group," diff")
    case "status": String.append(group," status")
    case "build": String.append(group," build")
    case "up": String.append(group," up")
    case "run": String.append(group," run")
    case "ps": String.append(group," ps")
    case "exec": String.append(group," exec")
    case _: group

def group_label(words: List<&2,String>, group: String) -> String:
  match words:
    case _ <> _ <> action <> _: action_label(group,action)
    case _: group

def script_label(words: List<&2,String>) -> String:
  match words:
    case "bash" <> "platform/enablement/git/transport/push.sh" <> _: "Guarded push"
    case "bash" <> path <> _: W.prefer(C.script_category(path),"bash")
    case _: "bash"

def build_payload(words: List<&2,String>) -> String:
  match words:
    case "--" <> "bash" <> rest: script_label("bash" <> rest)
    case _ <> rest: build_payload(rest)
    case []: "t3-build"

def operation_part(part: CommandPart) -> String:
  match part:
    case CommandPart{_,"git",action,category}: verb("git",action,Bool.not(String.eq(category,"Other Git command")))
    case CommandPart{input,"gh","pr",_}: group_label(String.split(input,' '),"gh pr")
    case CommandPart{input,"gh","run",_}: group_label(String.split(input,' '),"gh run")
    case CommandPart{_,"cargo",action,category}: verb("cargo",action,Bool.not(String.eq(category,"Other Rust command")))
    case CommandPart{_,"npm",action,category}: verb("npm",action,Bool.not(String.eq(category,"Package command")))
    case CommandPart{input,"docker","compose",_}: group_label(String.split(input,' '),"docker compose")
    case CommandPart{_,"docker",+action,_}: verb("docker",action,docker_verb(action))
    case CommandPart{input,"bash",_,_}: script_label(String.split(input,' '))
    case CommandPart{input,"t3-build",_,_}: build_payload(String.split(input,' '))
    case CommandPart{_,+program,_,_}:
      +safe = Bool.and(Nat.is_le(String.length(program),24n),executable(program))
      Bool.pick(String,safe,program,"shell command")

def stage_operation(parts: List<&2,CommandPart>) -> String:
  match parts:
    case []: ""
    case part <> []: operation_part(part)
    case part <> rest: String.concat([operation_part(part)," | ",stage_operation(rest)])

def operation_labels(stages: List<&2,CommandStage>, separator: String) -> List<&2,String>:
  match stages:
    case []: []
    case CommandStage{parts} <> rest:
      String.append(separator,stage_operation(parts)) <> operation_labels(rest," → ")

def operation(plan: CommandPlan) -> String:
  match plan:
    case CommandPlan{[]}: ""
    case CommandPlan{stages}: String.concat(operation_labels(stages,""))
