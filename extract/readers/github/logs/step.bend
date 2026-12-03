import Base
import ../evidence.bend as E
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes
import ../../../harness/codex/tool.bend as Codex
import ../../../../transform/native/input.bend as Input
import ../../../../transform/runtime/shell-plan.bend as Shell
import ../../../../transform/runtime/classify.bend as C
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V

def joined(values: List<&2,String>, +separator: String) -> String:
  match values:
    case []: ""
    case value <> []: value
    case value <> rest: String.concat([value,separator,joined(rest,separator)])

def preview_part(part: Shell.CommandPart) -> String:
  match part:
    case Shell.CommandPart{_,+program,+action,_}:
      +safe_program = Bool.or(Codex.permitted_program(program),E.one_of(program,["bash","sh","nl"]))
      +safe_action = Bool.or(Codex.permitted_action(program,action),
        Bool.and(String.eq(program,"npm"),String.eq(action,"run")))
      Bool.pick(String,safe_program,Bool.pick(String,safe_action,String.concat([program," ",action]),program),"unclassified-command")

def parts(values: List<&2,Shell.CommandPart>) -> List<&2,String>:
  match values:
    case []: []
    case item <> rest: preview_part(item) <> parts(rest)

def previews(values: List<&2,Shell.CommandStage>) -> List<&2,String>:
  match values:
    case []: []
    case Shell.CommandStage{items} <> rest:
      joined(parts(items)," | ") <> previews(rest)

def render_plan(plan: Shell.CommandPlan) -> String:
  match plan:
    case Shell.CommandPlan{stages}: joined(previews(stages),"; ")

def preview(parsed: Maybe<&2,V.Json>) -> String:
  match parsed:
    case Some{doc}: render_plan(Shell.command_plan(Input.wire(12n,doc)))
    case None{}: ""

def first_line(lines: List<&2,String>) -> String:
  match lines:
    case head <> _: head
    case []: ""

def contains_marker(+value: String, markers: List<&2,String>) -> Bool:
  match markers:
    case []: False{}
    case marker <> rest: Bool.or(String.contains(value,marker),contains_marker(value,rest))

def safe_name(+name: String, +script: String, +input: String) -> String:
  +plain = E.safe_atom(name,160n,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ._-()/,+[]@")
  +lower = String.to_lower(name)
  +blocked = contains_marker(lower,
    ["ghp_","gho_","ghu_","ghs_","ghr_","github_pat_","sk-proj-","sk-ant-","xoxb-","xoxp-","akia","password","credential"])
  +generated = String.eq(name,String.append("Run ",first_line(String.split(script,'\n'))))
  +ref = String.drop(name,4n)
  +action = Bool.and(String.contains(ref,"@"),Bool.and(String.contains(ref,"/"),Bool.not(String.contains(ref," "))))
  +safe_default = Bool.or(Bool.not(String.starts_with(name,"Run ")),Bool.or(action,Bool.not(String.is_empty(script))))
  +named = E.choose(Bool.and(safe_default,Bool.and(plain,Bool.not(blocked))),name)
  Bool.pick(String,Bool.and(generated,Bool.not(String.is_empty(script))),
    E.choose(Bool.not(String.is_empty(input)),String.append("Run ",input)),named)


def word(value: String) -> Bool:
  E.safe_atom(value, 256n, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.+/=:,")

def facts(words: List<&2, String>) -> String & String:
  match words:
    case "cargo" <> "build" <> _: ("cargo","build")
    case "cargo" <> "check" <> _: ("cargo","check")
    case "cargo" <> "test" <> _: ("cargo","test")
    case "cargo" <> "clippy" <> _: ("cargo","clippy")
    case "git" <> "push" <> _: ("git","push")
    case "git" <> "fetch" <> _: ("git","fetch")
    case "git" <> "commit" <> _: ("git","commit")
    case "npm" <> "ci" <> _: ("npm","ci")
    case "npm" <> "test" <> _: ("npm","test")
    case "npm" <> "run" <> "verify" <> _: ("npm","run verify")
    case "node" <> "--test" <> _: ("node","--test")
    case _: ("","")

def shell(+script: String) -> String & String:
  +words = String.split(script,' ')
  Bool.pick(String & String,List.all(~&2,~String,~word,words),facts(words),("",""))

def step_fields(+repo: String, +run: String, +attempt: U32, +job: String, +head: String,
    +step: U32, +status: String, +conclusion: String, +start: Nat, +end: Nat, +log: String, detail: (String & String) & List<&1,Bytes.Bytes & Json.Val>) -> E.Projection:
  match detail:
    case ((program,action),details):
      +valid = Bool.and(E.identifier(job),U32.is_gt(step,0))
      +started = E.known_clock(Bool.not(String.eq(conclusion,"skipped")),start)
      +completed = E.known_clock(Bool.and(E.terminal(status),E.ordered(started,end)),end)
      +step_text = Nat.show(U32.to_nat(step))
      +identity = String.concat([E.attempt_key(run,attempt),":",job,":",step_text])
      Bool.pick(E.Projection,valid,E.projection("github_actions_step",repo,identity,Nat.max(started,completed),List.append(&1,Bytes.Bytes & Json.Val,[
        E.string("runId",run),E.string("attempt",Nat.show(U32.to_nat(attempt))),E.string("jobId",job),E.string("headSha",head),
        E.number("stepNumber",U32.to_nat(step)),E.optional("status",E.source_status(status)),
        E.optional("conclusion",E.source_conclusion(conclusion,E.terminal(status))),
        E.clock("startedMs",started),E.clock("completedMs",completed),E.optional("program",program),E.optional("action",action),
        E.string("logCoverage",log)],details)),E.Rejected{})

def step(repo: String, run: String, attempt: U32, job: String, head: String, number: U32,
    status: String, conclusion: String, start: Nat, end: Nat, log: String, script: String) -> E.Projection:
  step_fields(repo,run,attempt,job,head,number,status,conclusion,start,end,log,(shell(script),[]))

def retry_log(+status: U32, invalid: Bool) -> Bool:
  Bool.and(Bool.not(invalid),Bool.or(U32.is_eq(status,0),U32.is_ge(status,500)))

def verifier_script(job: String, name: String, script: String) -> String:
  match job:
    case "platform / grafana-integration":
      E.choose(Bool.and(String.eq(name,"Run bash platform/enablement/grafana.sh"),
        String.eq(script,"bash platform/enablement/grafana.sh")),"platform/enablement/grafana.sh")
    case "platform / platform":
      E.choose(Bool.and(String.eq(name,"Run bash platform/enablement/verify.sh"),
        String.eq(script,"bash platform/enablement/verify.sh --etl")),"platform/enablement/verify.sh")
    case _: ""

def verifier_action(repo: String, workflow: String, path: String, bash: Bool, job: String, name: String, script: String) -> String:
  +scope = Bool.and(String.eq(repo,"tryapparent/plow"),
    Bool.and(String.eq(workflow,"434142952"),String.eq(path,".github/workflows/repository-policy.yml")))
  E.choose(Bool.and(scope,bash),verifier_script(job,name,script))

def detailed_name(+name: String, script: String, +input: String) -> String:
  +verifier = E.one_of(name,["Run bash platform/enablement/grafana.sh","Run bash platform/enablement/verify.sh"])
  Bool.pick(String,verifier,E.choose(Bool.not(String.is_empty(input)),String.append("Run ",input)),safe_name(name,script,input))

def step_detail(+repo: String, +name: String, +script: String, syntax: String, verifier: String) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  match verifier:
    case "":
      +input = preview(J.parse(syntax))
      (shell(script),[E.optional("stepName",detailed_name(name,script,input)),E.optional("toolInput",input)])
    case +action:
      (("bash",action),[E.string("stepName",C.ci_category(repo,"bash",action)),E.string("toolInput",script)])

def detailed_step(+repo: String, run: String, attempt: U32, job: String, head: String, number: U32,
    status: String, +conclusion: String, start: Nat, end: Nat, log: String, +script: String, +name: String,
    syntax: String, workflow: String, path: String, job_name: String, bash: Bool) -> E.Projection:
  +eligible = Bool.and(bash,Bool.not(String.eq(conclusion,"skipped")))
  +action = verifier_action(repo,workflow,path,eligible,job_name,name,script)
  step_fields(repo,run,attempt,job,head,number,status,conclusion,start,end,log,step_detail(repo,name,script,syntax,action))

def matches_header(+start: Nat, +end: Nat, +at: Nat, exact: Bool) -> Bool:
  +ordered = E.ordered(start,end)
  +opening = Bool.and(Nat.is_le(start,at),Nat.is_lt(at,Nat.add(start,1000n)))
  Bool.and(ordered,Bool.and(opening,Bool.or(exact,Nat.is_lt(start,end))))
