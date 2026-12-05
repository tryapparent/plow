import Base
import ../activity-spans.bend as S
import ../runtime/classify.bend as C
import ../runtime/json.bend as W
import ../runtime/pair.bend as P
import ../thread-command-links.bend as Link
import ../thread-trace/investigation.bend as I

type WaitTarget is Data:
  WaitTarget{id: String, title: String, repository: String, head: String, poll: String, preview: String, observer: String}

def last(parts: List<&2,String>) -> String:
  match parts:
    case []: ""
    case part <> []: part
    case _ <> rest: last(rest)

def words(parts: List<&2,String>) -> List<&2,String>:
  match parts:
    case []: []
    case "" <> rest: words(rest)
    case word <> rest: word <> words(rest)

def literal_path(path: String) -> Bool:
  match path:
    case SNil{}: True{}
    case SCon{char,tail}:
      +n = Char.to_u32(char)
      +digit = Bool.and(U32.is_ge(n,48),U32.is_le(n,57))
      +upper = Bool.and(U32.is_ge(n,65),U32.is_le(n,90))
      +lower = Bool.and(U32.is_ge(n,97),U32.is_le(n,122))
      +punctuation = Bool.or(U32.is_eq(n,95),Bool.and(U32.is_ge(n,45),U32.is_le(n,47)))
      Bool.and(Bool.or(Bool.or(digit,upper),Bool.or(lower,punctuation)),literal_path(tail))

def build_script(reversed: List<&2,String>) -> String:
  match reversed:
    case +path <> "bash" <> "--" <> flags:
      +runner = last(flags)
      +valid = Bool.and(String.eq(last(String.split(runner,'/')),"t3-build"),literal_path(runner))
      Bool.pick(String,Bool.and(valid,Bool.and(literal_path(path),String.ends_with(path,".sh"))),
        last(String.split(path,'/')),"")
    case _: ""

def simple_script(parts: List<&2,String>) -> String:
  match parts:
    case "bash" <> +path <> []:
      Bool.pick(String,Bool.and(literal_path(path),String.ends_with(path,".sh")),last(String.split(path,'/')),"")
    case _: ""

def arguments(parts: List<&2,String>) -> String:
  match parts:
    case []: ""
    case word <> rest: String.concat([" ",word,arguments(rest)])

def build_payload(parts: List<&2,String>, runner: Bool) -> String:
  match parts runner:
    case [] _: ""
    case "--" <> +command <> rest True{}:
      Bool.pick(String,literal_path(command),String.concat([last(String.split(command,'/')),arguments(rest)]),"")
    case _ <> rest _: build_payload(rest,runner)

def script(+input: String) -> String:
  +parts = words(String.split(last(String.split(input,'&')),' '))
  +safe = Bool.not(Bool.or(String.contains(input,"\""),Bool.or(String.contains(input,"'"),String.contains(input,"\\"))))
  +script = String.append(simple_script(words(String.split(input,' '))),build_script(List.reverse(&2,String,parts)))
  +runner = String.eq(last(String.split(C.first(parts),'/')),"t3-build")
  Bool.pick(String,safe,W.prefer(script,build_payload(parts,runner)),"")

def title(+preview: String) -> String:
  +arguments = Bool.pick(String,String.starts_with(preview,"exec_command: "),String.drop(preview,14n),preview)
  +input = Link.command(arguments)
  +fallback = C.first(String.split(arguments,'\n'))
  +line = C.first(String.split(input,'\n'))
  +short = script(line)
  +available = Bool.and(Bool.not(String.is_empty(fallback)),Bool.not(String.starts_with(fallback,"[")))
  +inspection = String.eq(C.shell_call(fallback,""),"File inspection")
  +plain = Bool.pick(String,String.starts_with(fallback,"set -"),"shell script",
    Bool.pick(String,inspection,"file inspection",fallback))
  +label = W.prefer(short,plain)
  Bool.pick(String,available,
    Bool.pick(String,Nat.is_le(String.length(label),44n),label,String.append(String.take(label,43n),"…")),"")

type LaunchPreview is Data:
  LaunchPreview{input: String, compoundOperation: String}

def target_parts(parts: List<&2,String>, id: String, launch: LaunchPreview, request: String) -> WaitTarget:
  match parts launch:
    case "ci-observer" <> repository <> run <> attempt <> head <> [] LaunchPreview{preview,_}:
      WaitTarget{id,String.concat(["Wait for GitHub Actions · ",run,"/",attempt]),repository,head,"GitHub Actions wait",preview,request}
    case "post-merge" <> repository <> +head <> [] LaunchPreview{preview,_}:
      WaitTarget{id,String.append("Post-merge verification · ",String.take(head,12n)),repository,head,"Poll · post-merge verification",preview,""}
    case "command" <> "platform/enablement/git/transport/push.sh" <> [] LaunchPreview{preview,_}:
      WaitTarget{id,"Guarded push","","","Guarded push",preview,""}
    case "command" <> "dashboard/enablement/verify.sh" <> [] LaunchPreview{preview,_}:
      WaitTarget{id,"Dashboard verification","","","Dashboard verification",preview,""}
    case "command" <> "dashboard/enablement/thread-trace-proof.sh" <> [] LaunchPreview{_,_}:
      WaitTarget{id,"Dashboard verification","","","Dashboard verification","",""}
    case "command" <> "github-actions-wait" <> [] LaunchPreview{preview,_}:
      WaitTarget{id,"GitHub Actions wait","","","GitHub Actions wait",preview,""}
    case _ LaunchPreview{+preview,operation}:
      +command = W.prefer(I.command(operation),title(preview))
      +known = W.named(command)
      WaitTarget{id,Bool.pick(String,known,String.append("Wait for ",command),"Waiting for process output"),"","",
        Bool.pick(String,known,String.append("Poll · ",command),"Process poll · command unknown"),preview,""}

def launch(+request: String) -> Bool:
  Bool.or(String.eq(request,"command"),Bool.or(String.starts_with(request,"command|"),
    Bool.or(String.starts_with(request,"post-merge|"),String.starts_with(request,"ci-observer|"))))

def one_observer(targets: List<&2,Maybe<&2,WaitTarget>>, +prior: Maybe<&2,WaitTarget>) -> Maybe<&2,WaitTarget>:
  match targets prior:
    case [] _: prior
    case Some{WaitTarget{_,_,_,_,_,_,""}} <> rest _: one_observer(rest,prior)
    case Some{observer} <> rest None{}: one_observer(rest,Some{observer})
    case _ _: None{}

def candidate_names(targets: List<&2,Maybe<&2,WaitTarget>>) -> List<&2,String>:
  match targets:
    case []: []
    case Some{WaitTarget{_,title,_,_,_,_,_}} <> rest: title <> candidate_names(rest)
    case None{} <> rest: "Process launch unresolved" <> candidate_names(rest)

def candidate_lines(names: List<&2,String>) -> String:
  match names:
    case []: ""
    case name <> []: name
    case name <> rest: String.concat([name,"\n",candidate_lines(rest)])

def batch_label(found: Maybe<&2,WaitTarget>, request: String, candidates: String) -> WaitTarget:
  match found:
    case Some{WaitTarget{id,title,repo,head,_,_,observer}}:
      WaitTarget{W.key(request,id),title,repo,head,"Parallel process wait",candidates,observer}
    case None{}: WaitTarget{request,"Parallel process waits","","","Parallel process wait",candidates,""}

def batch_group(+targets: List<&2,Maybe<&2,WaitTarget>>, request: String) -> WaitTarget:
  batch_label(one_observer(targets,None{}),request,candidate_lines(candidate_names(targets)))

type ParallelSlot is Data:
  ParallelSlot{handle: String, preview: String, request: String}

def parallel_pairs(handles: List<&2,String>, previews: List<&2,String>, requests: List<&2,String>, +out: List<&2,ParallelSlot>) -> List<&2,ParallelSlot>:
  match handles previews requests:
    case [] _ _:
      +empty = Nat.is_eq(Nat.add(S.count(~String,previews,0n),S.count(~String,requests,0n)),0n)
      Bool.pick(List<&2,ParallelSlot>,empty,out,[])
    case "-" <> rest _ <> tail _ <> tags: parallel_pairs(rest,tail,tags,out)
    case handle <> rest command <> tail request <> tags: parallel_pairs(rest,tail,tags,ParallelSlot{handle,command,request} <> out)
    case _ _ _: []

def defaults(handles: List<&2,String>, +value: String) -> List<&2,String>:
  match handles:
    case []: []
    case _ <> rest: value <> defaults(rest,value)

def slot_requests(tags: List<&2,String>, handles: List<&2,String>) -> List<&2,String>:
  match tags:
    case []: defaults(handles,"command")
    case _: tags

def slot_previews(lines: List<&2,String>, handles: List<&2,String>) -> List<&2,String>:
  match lines:
    case "exec_commands:" <> commands: commands
    case "" <> []: defaults(handles,"")
    case _: []

def parallel_slots(request: List<&2,String>, result: List<&2,String>, preview: String, tags: List<&2,String>) -> List<&2,ParallelSlot>:
  match request result:
    case "parallel" <> count <> [] "parallel" <> handles <> []:
      +ids = String.split(handles,',')
      +width = Nat.show(S.count(~String,ids,0n))
      Bool.pick(List<&2,ParallelSlot>,String.eq(count,width),
        parallel_pairs(ids,slot_previews(String.split(preview,'\n'),ids),slot_requests(tags,ids),[]),[])
    case _ _: []

def parallel_request(parts: List<&2,String>, result: String, preview: String) -> List<&2,ParallelSlot>:
  match parts:
    case base <> tags: parallel_slots(String.split(base,'|'),String.split(result,'|'),preview,tags)
    case []: []

def parallel(request: String, result: String, preview: String) -> List<&2,ParallelSlot>:
  parallel_request(String.split(request,';'),result,preview)

type WaitFact is Data:
  WaitFact{id: String, start: Nat, end: Nat, request: String, result: String, phase: String, preview: LaunchPreview}

def scoped_processes(handles: List<&2,String>, +session: String) -> List<&2,String>:
  match handles:
    case []: []
    case handle <> rest: "|" <> W.key(session,handle) <> scoped_processes(rest,session)

def scope_parts(parts: List<&2,String>, session: String, value: String) -> String:
  match parts:
    case +kind <> handle <> []:
      +scoped = Bool.or(String.eq(kind,"cell"),String.eq(kind,"process"))
      Bool.pick(String,scoped,String.concat([kind,"|",W.key(session,handle)]),value)
    case "processes" <> handles:
      String.concat("processes" <> scoped_processes(handles,session))
    case _: value

def scope(session: String, +value: String) -> String:
  scope_parts(String.split(value,'|'),session,value)

def parallel_facts(pairs: List<&2,ParallelSlot>, +session: String, +id: String, +a: Nat, +b: Nat,
    +out: List<&2,WaitFact>) -> List<&2,WaitFact>:
  match pairs:
    case []: out
    case ParallelSlot{+handle,preview,request} <> rest:
      +key = String.append(id,String.append(":process:",handle))
      +result = scope(session,String.append("process|",handle))
      parallel_facts(rest,session,id,a,b,WaitFact{key,a,b,request,result,"",LaunchPreview{preview,""}} <> out)

def facts(calls: List<&2,P.Call>, +out: List<&2,WaitFact>) -> List<&2,WaitFact>:
  match calls:
    case []: out
    case P.Call{P.Identity{_,+session,invocation},_,_,_,_,P.Known{+a},P.Known{+b},_,False{},_,_,tool,+input,_,request,result,phase,_} <> rest:
      +declared = P.text_value(request)
      +res = P.text_value(result)
      +preview = P.preview_value(input)
      +name = C.tool_leaf(P.text_value(tool))
      +process = Bool.and(String.starts_with(res,"process|"),Link.shell(name,preview))
      +cell_launch = Bool.and(String.starts_with(res,"cell|"),String.eq(name,"exec"))
      +req = W.prefer(declared,Bool.pick(String,process,"command",Bool.pick(String,cell_launch,"cell-launch","")))
      +producer = launch(req)
      +event = P.text_value(phase)
      +id = String.append("codex:",W.key(session,invocation))
      +keep = Bool.and(S.valid(a,b),Bool.or(W.named(req),Bool.or(W.named(res),W.named(event))))
      +parallel = parallel_facts(Bool.pick(List<&2,ParallelSlot>,S.valid(a,b),parallel(req,res,preview),[]),session,id,a,b,out)
      +launch = Bool.pick(LaunchPreview,producer,LaunchPreview{preview,P.preview_operation(input)},LaunchPreview{"",""})
      facts(rest,Bool.pick(List<&2,WaitFact>,keep,WaitFact{id,a,b,
        scope(session,req),scope(session,res),event,launch} <> parallel,parallel))
    case _ <> rest: facts(rest,out)
