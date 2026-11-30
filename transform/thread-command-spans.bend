import Base
import ./runtime/json.bend as W
import ./runtime/rank.bend as R
import ./runtime/shell-plan.bend as Shell
import ./thread-command-links.bend as Link

def status(parallel: Bool, stages: Nat) -> String:
  match parallel stages:
    case True{} 1n: "estimated_parallel"
    case True{} _: "estimated_parallel_in_even_split"
    case False{} _: "estimated_sequential_even_split"

def parts(values: List<&2,Shell.CommandPart>, +parent: String, +evidence: String, +a: Nat, +b: Nat,
    +method: String, +index: Nat, +out: List<&2,Link.Span>) -> Nat & List<&2,Link.Span>:
  match values:
    case []: (index, out)
    case Shell.CommandPart{input,+program,+category} <> rest:
      +id = String.concat([parent,"/part/",Nat.show(index)])
      +label = String.append(W.prefer(category,program)," · estimated")
      +span : Link.Span = Link.Span{id,parent,label,"transform",evidence,method,a,b,"",program,input,"",category,"command_execution"}
      parts(rest,parent,evidence,a,b,method,Nat.add(index,1n),span <> out)

def parallel(values: List<&2,Shell.CommandPart>) -> Bool:
  match values:
    case _ <> _ <> _: True{}
    case _: False{}

def stages(values: List<&2,Shell.CommandStage>, +parent: String, +evidence: String, +at: Nat, +elapsed: Nat,
    +count: Nat, +index: Nat, result: Nat & List<&2,Link.Span>) -> List<&2,Link.Span>:
  match values result:
    case [] Tuple{_,out}: out
    case Shell.CommandStage{+items} <> rest Tuple{part,out}:
      +next = Nat.add(index,1n)
      +method = status(parallel(items),count)
      +end = Nat.add(at,R.share("sequential",elapsed,count,index))
      stages(rest,parent,evidence,end,elapsed,count,next,parts(items,parent,evidence,at,end,method,part,out))

def stage_count(values: List<&2,Shell.CommandStage>, +total: Nat) -> Nat:
  match values:
    case []: total
    case _ <> rest: stage_count(rest,Nat.add(total,1n))

def classified(category: String, fallback: String) -> String:
  match category:
    case "": fallback
    case _: String.append("Command execution · ",category)

def project(plan: Shell.CommandPlan, measured: Link.Span, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match plan measured:
    case Shell.CommandPlan{[]} _: measured <> out
    case Shell.CommandPlan{Shell.CommandStage{Shell.CommandPart{_,program,+category} <> []} <> []}
         Link.Span{id,parent,name,source,evidence,method,a,b,url,_,input,fingerprint,_,_}:
      Link.Span{id,parent,classified(category,name),source,evidence,method,a,b,url,program,input,fingerprint,category,"command_execution"} <> out
    case Shell.CommandPlan{+values} Link.Span{+id,_,_,_,+evidence,_,+a,+b,_,_,_,_,_,_}:
      stages(values,id,evidence,a,Nat.sub(b,a),stage_count(values,0n),1n,(1n,measured <> out))

def command(+syntax: W.Value, +measured: Link.Span, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match measured:
    case Link.Span{_,_,_,_,_,_,_,_,_,_,input,_,_,_}:
      Bool.pick(List<&2,Link.Span>,W.named(input),project(Shell.command_plan(syntax),measured,out),measured <> out)
