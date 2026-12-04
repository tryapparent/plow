import Base
import ../critical-path/main.bend as Path
import ../runtime/json.bend as W
import ../runtime/shell-plan.bend as Shell
import ../runtime/classify.bend as Classify
import ../thread-command-links.bend as Link

def command(label: String) -> String:
  match label:
    case "sleep": ""
    case "bash": ""
    case "sh": ""
    case "python": ""
    case "python3": ""
    case "node": ""
    case "t3-build": ""
    case "git": ""
    case "gh": ""
    case "gh pr": ""
    case "gh run": ""
    case "cargo": ""
    case "npm": ""
    case "docker": ""
    case "docker compose": ""
    case "shell command": ""
    case "set": ""
    case "umask": ""
    case other: other

def named_step(+name: String) -> String:
  +generic = Bool.or(String.starts_with(name,"CI step"),Bool.or(String.starts_with(name,"CI job"),String.starts_with(name,"Run bash")))
  Bool.pick(String,generic,"",name)

def tool_label(name: String) -> String:
  match name:
    case "File editing": "File editing"
    case "Web search": "Web search"
    case "Grafana API request": "Grafana API request"
    case "Image inspection": "Image inspection"
    case _: ""

def span_label(source: String, activity: String, +name: String, single: String) -> String:
  match source activity:
    case "codex_history" "command_execution": command(single)
    case "codex_history" "tool_call": tool_label(name)
    case "github_history" "ci_execution": named_step(name)
    case _ "ci_wait": Bool.pick(String,String.starts_with(name,"Waiting for CI"),"GitHub Actions checks",named_step(name))
    case _ _: ""

def append(single: Map<&2,String> & String, id: String, source: String, activity: String, name: String,
    out: Map<&2,String>) -> Map<&2,String> & Map<&2,String>:
  match single:
    case (labels,label): (labels,Map.set(&2,String,out,id,span_label(source,activity,name,label)))

def collect(spans: List<&2,Link.Span>, state: Map<&2,String> & Map<&2,String>) -> Map<&2,String>:
  match spans state:
    case [] Tuple{_,out}: out
    case Link.Span{+id,_,name,source,_,_,_,_,_,_,_,_,_,activity} <> rest Tuple{labels,out}:
      collect(rest,append(Map.get(String,"",labels,id),id,source,activity,name,out))

def index(spans: List<&2,Link.Span>, labels: Map<&2,String>, out: Map<&2,String>) -> Map<&2,String>:
  collect(spans,(labels,out))

def wait_words(words: List<&2,String>) -> Bool:
  match words:
    case [+program]: Bool.and(W.named(command(program)),Shell.executable(program))
    case ["cargo",action]: Bool.not(String.eq(Classify.rust_category(action),"Other Rust command"))
    case ["git",action]: Bool.not(String.eq(Classify.git_category(action),"Other Git command"))
    case ["gh","run"]: True{}
    case ["gh","pr"]: True{}
    case ["docker",action]: Shell.docker_verb(action)
    case ["gh","run",action]: Bool.not(String.eq(Shell.action_label("gh run",action),"gh run"))
    case ["gh","pr",action]: Bool.not(String.eq(Shell.action_label("gh pr",action),"gh pr"))
    case ["docker","compose",action]: Bool.not(String.eq(Shell.action_label("docker compose",action),"docker compose"))
    case _: False{}

def poll_target(+target: String) -> String:
  +script = Bool.and(String.ends_with(target,".sh"),
    Shell.executable(String.take(target,Nat.sub(String.length(target),3n))))
  +literal = Bool.and(wait_words(String.split(target,' ')),Bool.not(String.contains(target,"…")))
  Bool.pick(String,Bool.or(script,literal),String.append("Wait for ",target),"")

def wait_label(+operation: String) -> String:
  match operation:
    case "Guarded push": "Guarded push"
    case "Poll · Guarded push": "Guarded push"
    case "Dashboard verification": "Dashboard verification"
    case "Poll · Dashboard verification": "Dashboard verification"
    case "Poll · Platform verification": "Wait for Platform verification"
    case "Poll · Transform verification": "Wait for Transform verification"
    case "Poll · Grafana integration": "Wait for Grafana integration"
    case "GitHub Actions wait": "GitHub Actions wait"
    case "Rollout and Viewer verification": "Rollout and Viewer verification"
    case "Poll · post-merge verification": "Post-merge verification"
    case _:
      Bool.pick(String,String.starts_with(operation,"Poll · "),poll_target(String.drop(operation,7n)),"")

def investigation(estimated: Bool, activity: String, operation: String, observed: String) -> String:
  match estimated activity:
    case True{} "command_execution": command(operation)
    case _ "process_wait": wait_label(operation)
    case _ "ci_wait": W.prefer(wait_label(operation),observed)
    case _ _: observed

def add(found: Map<&2,String> & String, row: Path.Interval, out: List<&2,Path.Interval>) -> Map<&2,String> & List<&2,Path.Interval>:
  match found row:
    case Tuple{labels,observed} Path.Interval{+activity,start,end,span,+operation,+estimated,_}:
      (labels,Path.Interval{activity,start,end,span,operation,estimated,investigation(estimated,activity,operation,observed)} <> out)

def project(rows: List<&2,Path.Interval>, state: Map<&2,String> & List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match rows state:
    case [] Tuple{_,out}: List.reverse(&2,Path.Interval,out)
    case Path.Interval{activity,start,end,+span,operation,estimated,label} <> rest Tuple{names,out}:
      project(rest,add(Map.get(String,"",names,span),Path.Interval{activity,start,end,span,operation,estimated,label},out))

def annotate(rows: List<&2,Path.Interval>, names: Map<&2,String>, out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  project(rows,(names,out))
