import Base
import ../runtime/json.bend as W
import ../runtime/shell-plan.bend as Shell
import ../runtime/classify.bend as Classify

def command(+label: String) -> String:
  +generic = Shell.allowed(label,["sleep","bash","sh","python","python3","node","t3-build","git","gh","gh pr","gh run",
    "cargo","npm","docker","docker compose","shell command","unclassified-command","set","umask","time"])
  Bool.pick(String,generic,"",label)

def named_step(+name: String) -> String:
  +generic = Bool.or(Shell.allowed(name,["CI attempt","CI job","CI step"]),Bool.or(
    String.starts_with(name,"CI attempt "),Bool.or(String.starts_with(name,"CI step"),
      Bool.or(String.starts_with(name,"CI job"),String.starts_with(name,"Run bash")))))
  Bool.pick(String,generic,"",name)

def named_job(parts: List<&2,String>) -> String:
  match parts:
    case +name <> _ <> []:
      +label = String.take(name,Nat.sub(String.length(name),1n))
      Bool.pick(String,W.named(label),String.append("CI job · ",label),"")
    case _: ""

def tool_label(name: String) -> String:
  match name:
    case "File editing": "File editing"
    case "Web search": "Web search"
    case "Grafana API request": "Grafana API request"
    case "Image inspection": "Image inspection"
    case _: ""

def span_label(source: String, activity: String, +name: String, +single: String) -> String:
  match activity:
    case "command_execution": Bool.pick(String,String.eq(source,"codex_history"),command(single),"")
    case "tool_call": Bool.pick(String,String.eq(source,"codex_history"),tool_label(name),"")
    case "ci_execution":
      +wrapper = Bool.or(String.contains(single," · bash "),Bool.or(String.contains(single," · sh "),String.contains(single," · ./")))
      +fallback = Bool.pick(String,String.starts_with(name,"Run "),W.prefer(command(single),named_step(name)),named_step(name))
      +step = Bool.pick(String,wrapper,single,fallback)
      +job = Bool.pick(String,String.starts_with(name,"CI job · "),named_job(String.split(String.drop(name,9n),'#')),"")
      +label = W.prefer(step,job)
      Bool.pick(String,String.eq(source,"github_history"),label,"")
    case _: ""

def wait_verb(program: String, action: String) -> Bool:
  match program:
    case "cargo": Bool.not(String.eq(Classify.rust_category(action),"Other Rust command"))
    case "git": Bool.not(String.eq(Classify.git_category(action),"Other Git command"))
    case "docker": Shell.docker_verb(action)
    case _: False{}

def wait_group(program: String, +group: String, action: String) -> Bool:
  match program:
    case "gh": Bool.and(Bool.or(String.eq(group,"pr"),String.eq(group,"run")),W.named(Shell.action_label("",action)))
    case "docker": Bool.and(String.eq(group,"compose"),W.named(Shell.action_label("",action)))
    case _: False{}

def wait_words(words: List<&2,String>) -> Bool:
  match words:
    case [+program]: Bool.and(W.named(command(program)),Shell.executable(program))
    case [program,action]: wait_verb(program,action)
    case [program,group,action]: wait_group(program,group,action)
    case _: False{}

def poll_target(+target: String) -> String:
  +script = Bool.and(String.ends_with(target,".sh"),
    Shell.executable(String.take(target,Nat.sub(String.length(target),3n))))
  +literal = Bool.and(wait_words(String.split(target,' ')),Bool.not(String.contains(target,"…")))
  Bool.pick(String,Bool.or(script,literal),String.append("Wait for ",target),"")

type NamedWait is Data:
  NamedWait{operation: String, label: String}

def reviewed_wait(+operation: String, candidates: List<&2,NamedWait>, fallback: String) -> String:
  match candidates:
    case []: fallback
    case NamedWait{candidate,label} <> rest:
      Bool.pick(String,String.eq(candidate,operation),label,reviewed_wait(operation,rest,fallback))

def wait_label(+operation: String) -> String:
  +fallback = Bool.pick(String,String.starts_with(operation,"Poll · "),poll_target(String.drop(operation,7n)),"")
  reviewed_wait(operation,[NamedWait{"Guarded push","Guarded push"},NamedWait{"Poll · Guarded push","Guarded push"},
    NamedWait{"Dashboard verification","Dashboard verification"},NamedWait{"Poll · Dashboard verification","Dashboard verification"},
    NamedWait{"Poll · Platform verification","Wait for Platform verification"},NamedWait{"Poll · Transform verification","Wait for Transform verification"},
    NamedWait{"Poll · Grafana integration","Wait for Grafana integration"},
    NamedWait{"Rollout and Viewer verification","Rollout and Viewer verification"},NamedWait{"Poll · post-merge verification","Post-merge verification"}],fallback)

def label(source: String, activity: String, name: String, +planned: String, +credited: String) -> String:
  +batch = Bool.or(String.contains(planned," → "),String.contains(planned," | "))
  W.prefer(wait_label(credited),span_label(source,activity,name,Bool.pick(String,batch,"",planned)))

def compound(+operation: String) -> Bool:
  Bool.or(String.contains(operation," → "),String.contains(operation," | "))
