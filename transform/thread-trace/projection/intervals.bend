import Base
import ../../activity-spans.bend as S
import ../../runtime/classify.bend as C
import ../../runtime/json.bend as W
import ../../thread-lifecycle.bend as Life
import ../../thread-command-links.bend as Link
import ../../thread-command-spans.bend as Command
import ../spend/run-bindings.bend as Bindings
import ../command-stages.bend as Stages

def add(+span: Link.Span, from: Nat, to: Nat, +tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match span:
    case Link.Span{_,_,_,_,_,_,a,b,_,_,_,_,_,_}:
      Bool.pick(List<&2,Link.Span>,S.touches_window(a,b,from,to),span <> tail,tail)

def ci_url(repo: String,run: String) -> String:
  String.concat(["https://github.com/",repo,"/actions/runs/",run])

def command_operation(command: S.ToolEvidence, source: String, +id: String, run: String, +name: String,
    status: String, +s: Nat, +e: Nat, input: String, lo: Nat, hi: Nat, +tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match command:
    case S.ToolEvidence{fingerprint,syntax}:
      +measured : Link.Span = Link.Span{String.append("operation:",id),Bindings.run_key(run),name,source,id,status,s,e,"","",input,fingerprint,"","command_execution"}
      Bool.pick(List<&2,Link.Span>,Bool.and(W.named(name),S.touches_window(s,e,lo,hi)),Command.command(syntax,measured,tail),tail)

def project_kind(kind: String, +source: String, +id: String, +run: String, session: String, +group: String,
    +status: String, first: Nat, +s: Nat, +e: Nat, +repo: String, +attempt: String, sha: String, +job: String,
    +input: String, command: S.ToolEvidence, +lo: Nat, +hi: Nat, +tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match kind:
    case "run":
      +active = add(Link.Span{Bindings.run_key(run),"","Agent run",source,id,status,s,e,"","","","","","model_call"},lo,hi,tail)
      Bool.pick(List<&2,Link.Span>,Life.terminal(status),
        add(Link.Span{String.append("end:",id),"","Agent run ended",source,id,status,e,e,"","","","","",""},lo,hi,active),active)
    case "t3_human_input":
      add(Link.Span{String.append("input:",id),"","Human input",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_notification":
      add(Link.Span{String.append("notification:",id),"","T3 notification",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_scheduled_trigger":
      add(Link.Span{String.append("schedule:",id),"","Scheduled request",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_agent_handoff":
      add(Link.Span{String.append("handoff:",id),"","Agent handoff",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_inter_run":
      add(Link.Span{String.append("gap:",id),"",group,source,id,status,s,e,"","","","","",session},lo,hi,tail)
    case "t3_ci_wait":
      +url = String.concat(["https://github.com/",repo,"/pull/",group])
      +name = String.concat(["Waiting for CI · PR #",group])
      add(Link.Span{String.append("ci-wait:",id),"",name,source,id,status,s,e,url,"","","","","ci_wait"},lo,hi,tail)
    case "operation":
      command_operation(command,source,id,run,S.safe_operation(group),status,s,e,input,lo,hi,tail)
    case "github_actions_attempt":
      +key = Stages.ci_key(repo,run,attempt,sha)
      +url = String.concat([ci_url(repo,run),"/attempts/",attempt])
      +wait = add(Link.Span{String.append("queue:",key),input,"CI attempt queue",source,id,"",first,s,url,"","","","","ci_queue"},lo,hi,tail)
      +name = String.concat(["CI attempt ",attempt," · ",repo," #",run])
      add(Link.Span{key,input,name,source,id,status,s,e,url,"","","","","ci_execution"},lo,hi,wait)
    case "github_actions_job":
      +workflow = Stages.ci_key(repo,run,attempt,sha)
      +parent = Bool.pick(String,W.named(input),input,workflow)
      +key = String.concat([workflow,"/job/",job])
      +url = String.concat([ci_url(repo,run),"/job/",job])
      +wait = add(Link.Span{String.append("queue:",key),parent,"CI job queue",source,id,"",first,s,url,"","","","","ci_queue"},lo,hi,tail)
      +name = String.concat(["CI job · ",group," #",job])
      add(Link.Span{key,parent,name,source,id,status,s,e,url,"","","","","ci_execution"},lo,hi,wait)
    case "github_actions_step":
      +parent = String.concat([Stages.ci_key(repo,run,attempt,sha),"/job/",job])
      +step = Nat.show(first)
      +key = String.concat([parent,"/step/",step])
      +url = String.concat([ci_url(repo,run),"/job/",job,"#step:",step,":1"])
      Bool.pick(List<&2,Link.Span>,S.touches_window(s,e,lo,hi),
        Command.ci_step(command,repo,Link.Span{key,parent,String.append("CI step ",step),source,id,status,s,e,url,"",input,"",C.ci_category(repo,session,group),"ci_execution"},tail),tail)
    case _: tail

def project(row: S.Evidence, lo: Nat, +hi: Nat, tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match row:
    case S.Evidence{"t3_history","run",id,_,run,_,_,"running",_,seen,_,_,+s,0n,_,_,_,_,_,_}:
      add(Link.Span{Bindings.run_key(run),"","Agent run · last seen running","t3_history",id,"running",s,Life.observed_prefix(s,seen,hi),
        "","","","","","running"},lo,hi,tail)
    case S.Evidence{source,kind,id,_,run,session,group,status,_,_,_,first,s,e,repo,attempt,sha,job,input,command}:
      project_kind(kind,source,id,run,session,group,status,first,s,e,repo,attempt,sha,job,input,command,lo,hi,tail)

def contextual(row: S.Evidence, from: Nat, to: Nat, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  project(row,from,to,out)
