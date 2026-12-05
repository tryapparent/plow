import Base
import ./runtime/json.bend as W
import ./runtime/rank.bend as R
import ./runtime/shell-plan.bend as Shell
import ./thread-command-links.bend as Link
import ./activity-spans.bend as S
import ./thread-trace/ci-command-spans.bend as Measured

def status(parallel: Bool, stages: Nat) -> String:
  match parallel stages:
    case True{} 1n: "estimated_parallel"
    case True{} _: "estimated_parallel_in_even_split"
    case False{} _: "estimated_sequential_even_split"

def parts(values: List<&2,Shell.CommandPart>, +parent: String, +evidence: String, +url: String, +a: Nat, +b: Nat,
    +method: String, +index: Nat, +out: List<&2,Link.Span>) -> Nat & List<&2,Link.Span>:
  match values:
    case []: (index, out)
    case Shell.CommandPart{input,+program,_,+category} <> rest:
      +id = String.concat([parent,"/part/",Nat.show(index)])
      +label = String.append(W.prefer(category,Bool.pick(String,String.eq(program,"unclassified-command"),"Unclassified command",program))," · estimated")
      +span : Link.Span = Link.Span{id,parent,label,"transform",evidence,method,a,b,url,program,input,"",category,"command_execution"}
      parts(rest,parent,evidence,url,a,b,method,Nat.add(index,1n),span <> out)

def parallel(values: List<&2,Shell.CommandPart>) -> Bool:
  match values:
    case _ <> _ <> _: True{}
    case _: False{}

def stages(values: List<&2,Shell.CommandStage>, +parent: String, +evidence: String, +url: String, +at: Nat, +elapsed: Nat,
    +count: Nat, +index: Nat, result: Nat & List<&2,Link.Span>) -> List<&2,Link.Span>:
  match values result:
    case [] Tuple{_,out}: out
    case Shell.CommandStage{+items} <> rest Tuple{part,out}:
      +next = Nat.add(index,1n)
      +method = status(parallel(items),count)
      +end = Nat.add(at,R.share("sequential",elapsed,count,index))
      stages(rest,parent,evidence,url,end,elapsed,count,next,parts(items,parent,evidence,url,at,end,method,part,out))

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
    case Shell.CommandPlan{Shell.CommandStage{Shell.CommandPart{_,program,_,+category} <> []} <> []}
         Link.Span{id,parent,name,source,evidence,method,a,b,url,_,input,fingerprint,_,_}:
      Link.Span{id,parent,classified(category,name),source,evidence,method,a,b,url,program,input,fingerprint,category,"command_execution"} <> out
    case Shell.CommandPlan{+values} Link.Span{+id,_,_,_,+evidence,_,+a,+b,+url,_,_,_,_,_}:
      stages(values,id,evidence,url,a,Nat.sub(b,a),stage_count(values,0n),1n,(1n,measured <> out))

def command(+syntax: W.Value, +measured: Link.Span, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match measured:
    case Link.Span{_,_,_,_,_,_,_,_,_,_,input,_,_,_}:
      Bool.pick(List<&2,Link.Span>,W.named(input),project(Shell.command_plan(syntax),measured,out),measured <> out)

def ci(plan: Shell.CommandPlan, parent: Link.Span, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match plan parent:
    case Shell.CommandPlan{[]} _: parent <> out
    case Shell.CommandPlan{Shell.CommandStage{Shell.CommandPart{_,program,_,category} <> []} <> []}
         Link.Span{id,parent,name,source,evidence,state,a,b,url,_,input,fingerprint,legacy,activity}:
      Link.Span{id,parent,name,source,evidence,state,a,b,url,program,input,fingerprint,W.prefer(category,legacy),activity} <> out
    case Shell.CommandPlan{+values} Link.Span{+id,_,_,_,+evidence,_,+a,+b,+url,_,_,_,_,_}:
      stages(values,id,evidence,url,a,Nat.sub(b,a),stage_count(values,0n),1n,(1n,parent <> out))

def ci_step(command: S.ToolEvidence, repo: String, span: Link.Span, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match command span:
    case S.ToolEvidence{_,+syntax} Link.Span{id,parent,+base,source,evidence,status,a,b,url,program,input,fingerprint,+category,activity}:
      +fallback = Bool.pick(String,W.named(category),String.concat([base," · ",category]),base)
      +name = W.prefer(W.field(syntax,"stepName"),fallback)
      +step : Link.Span = Link.Span{id,parent,name,source,evidence,status,a,b,url,program,input,fingerprint,category,activity}
      Measured.project(W.at(syntax,"scriptCommands"),repo,step,ci(Shell.command_plan(syntax),step,out),out)
