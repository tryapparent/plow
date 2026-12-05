import Base
import ../evidence.bend as E
import ./script-path.bend as Path
import ./workflow.bend as Workflow
import ./command-receipts.bend as Commands
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes
import ../../../harness/codex/tool.bend as Codex
import ../../../../transform/native/input.bend as Input
import ../../../../transform/runtime/shell-plan.bend as Shell
import ../../../../transform/runtime/classify.bend as C
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V

type Dispatch is Data:
  Dispatch{at: Nat, script: String, shell: String, prepared: String, suite: String}

type ActionLog is Data:
  ActionLog{at: Nat, action: String, inputs: String, dispatches: List<&2,Dispatch>}

def joined(values: List<&2,String>, +separator: String) -> String:
  match values:
    case []: ""
    case value <> []: value
    case value <> rest: String.concat([value,separator,joined(rest,separator)])

def preview_part(part: Shell.CommandPart) -> String:
  match part:
    case Shell.CommandPart{_,+program,+action,_}:
      +safe_program = Bool.or(Codex.permitted_program(program),E.one_of(program,["bash","sh","nl","head","sort","uniq","cut"]))
      +git_switch = Bool.and(String.eq(program,"git"),E.one_of(action,["switch","checkout"]))
      +safe_action = Bool.or(Codex.permitted_action(program,action),
        Bool.or(git_switch,Bool.and(String.eq(program,"npm"),E.one_of(action,["run","run verify"]))))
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

def verifier_scope(repo: String, workflow: String, path: String) -> Bool:
  Bool.and(String.eq(repo,"tryapparent/plow"),
    Bool.and(String.eq(workflow,"434142952"),String.eq(path,".github/workflows/repository-policy.yml")))

def verifier_action(repo: String, workflow: String, path: String, bash: Bool, job: String, name: String, script: String) -> String:
  E.choose(Bool.and(verifier_scope(repo,workflow,path),bash),verifier_script(job,name,script))

def dispatches(blocks: List<&2,Dispatch>) -> List<&2,Dispatch>:
  match blocks:
    case []: []
    case +block <> rest:
      match block:
        case Dispatch{_,script,_,_,_}:
          +header = first_line(String.split(script,'\n'))
          +tail = dispatches(rest)
          Bool.pick(List<&2,Dispatch>,String.eq(header,"case \"$PLOW_VERIFY_SUITE\" in"),block <> tail,tail)

def wrapped_dispatch(blocks: List<&2,Dispatch>, +opened: Nat, inputs: String, start: Nat, end: Nat) -> String:
  match blocks:
    case Dispatch{+at,script,"shell: /usr/bin/bash --noprofile --norc -e -o pipefail {0}","1",+suite} <> []:
      +expected = String.concat(["case \"$PLOW_VERIFY_SUITE\" in\n",
        "  etl) bash platform/enablement/verify.sh --etl ;;\n",
        "  grafana) bash platform/enablement/grafana.sh ;;\n","  *) exit 2 ;;\n","esac"])
      +ordered = Bool.and(E.ordered(start,opened),Bool.and(Nat.is_lt(opened,at),Nat.is_lt(at,end)))
      +bound = String.eq(inputs,String.append("  suite: ",suite))
      +command = Bool.pick(String,String.eq(suite,"etl"),"bash platform/enablement/verify.sh --etl",
        E.choose(String.eq(suite,"grafana"),"bash platform/enablement/grafana.sh"))
      E.choose(Bool.and(ordered,Bool.and(bound,String.eq(script,expected))),command)
    case _: ""

def wrapped_script(action: Maybe<&2,ActionLog>, start: Nat, end: Nat) -> String:
  match action:
    case Some{ActionLog{opened,"./platform/enablement/verification/images",inputs,blocks}}:
      wrapped_dispatch(dispatches(blocks),opened,inputs,start,end)
    case _: ""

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

def direct_detail(+repo: String, name: String, +script: String, syntax: String, +verifier: String, bash: Bool) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  +path = C.script_command(String.split(script,' '))
  +known = Bool.and(bash,Bool.and(String.eq(repo,"tryapparent/plow"),Bool.not(String.is_empty(path))))
  +ordinary = Bool.and(known,String.is_empty(C.verifier_category(path)))
  Bool.pick((String & String) & List<&1,Bytes.Bytes & Json.Val>,ordinary,
    (("bash",path),[E.string("stepName",String.append("Run ",script)),E.string("toolInput",script)]),
    step_detail(repo,name,script,syntax,verifier))

def action_detail(repo: String, name: String, script: String, syntax: String, direct: String, confirmed: String, wrapped: String, bash: Bool) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  match confirmed:
    case "": direct_detail(repo,name,script,syntax,direct,bash)
    case +action:
      +label = String.append(C.ci_category(repo,"bash",action)," (action)")
      (("bash",action),[E.string("stepName",label),E.string("toolInput",wrapped)])

def called_workflow(source: String, name: String) -> String:
  Workflow.called_file(source,name)

def working_directory(source: String, job: String, script: String, label: String, successful: String) -> String:
  Workflow.directory(source,job,script,label,successful)

def wrapper_candidate(script: String) -> Bool:
  Path.candidate(script)

def rooted_detail(repo: String, command: Path.Invocation,
    detail: (String & String) & List<&1,Bytes.Bytes & Json.Val>) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  match command:
    case Path.Invocation{+program,+path,+args}:
      +input = Path.input(program,path,args)
      Bool.pick((String & String) & List<&1,Bytes.Bytes & Json.Val>,String.is_empty(path),detail,
        ((program,path),[E.string("stepName",String.append("Run ",input)),E.string("toolInput",input),
          E.string("scriptOperation",String.concat([repo," · ",path,args]))]))

def rooted(repo: String, script: String, working: String,
    detail: (String & String) & List<&1,Bytes.Bytes & Json.Val>) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  rooted_detail(repo,Path.command(working,String.split(script,' ')),detail)

def existing_wrapper(repo: String, path: String, args: String,
    detail: (String & String) & List<&1,Bytes.Bytes & Json.Val>) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  match detail:
    case (identity,fields):
      (identity,E.string("scriptOperation",String.concat([repo," · ",path,args])) <> fields)

def route_detail(resolved: Bool, confirmed: Bool, repo: String, script: String, working: String, path: String, args: String,
    detail: (String & String) & List<&1,Bytes.Bytes & Json.Val>) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  match resolved confirmed:
    case True{} _: rooted(repo,script,working,detail)
    case False{} True{}: existing_wrapper(repo,path,args,detail)
    case False{} False{}: detail

def detailed_step(+repo: String, run: String, attempt: U32, job: String, head: String, number: U32,
    status: String, +conclusion: String, +start: Nat, +end: Nat, log: String, +script: String, +name: String,
    syntax: String, +workflow: String, +path: String, +job_name: String, +bash: Bool, +working: String, commands: String, composite: Maybe<&2,ActionLog>) -> E.Projection:
  +eligible = Bool.not(String.eq(conclusion,"skipped"))
  +direct = verifier_action(repo,workflow,path,Bool.and(bash,eligible),job_name,name,script)
  +wrapped = wrapped_script(composite,start,end)
  +action = verifier_action(repo,workflow,path,eligible,job_name,name,wrapped)
  +coverage = Bool.pick(String,String.is_empty(action),log,"available")
  detail = action_detail(repo,name,script,syntax,direct,action,wrapped,Bool.and(bash,eligible))
  +confirmed = Bool.or(Bool.not(String.is_empty(direct)),Bool.not(String.is_empty(action)))
  +preview = Bool.pick(String,String.is_empty(action),script,wrapped)
  +wrapper = Bool.pick(String,String.is_empty(action),direct,action)
  +args = Bool.pick(String,String.ends_with(preview," --etl")," --etl","")
  +resolved = Bool.and(eligible,Bool.not(String.is_empty(working)))
  +worker = Bool.and(eligible,Bool.and(verifier_scope(repo,workflow,path),
    Bool.and(String.eq(job_name,"platform / worker-policies"),String.eq(name,"Prepare Platform worker policies"))))
  +command_wrapper = Bool.pick(String,worker,"worker-policies",wrapper)
  step_fields(repo,run,attempt,job,head,number,status,conclusion,start,end,coverage,
    Commands.attach(commands,command_wrapper,start,end,route_detail(resolved,confirmed,repo,script,working,wrapper,args,detail)))

def matches_header(+start: Nat, +end: Nat, +at: Nat, exact: Bool) -> Bool:
  +ordered = E.ordered(start,end)
  +opening = Bool.and(Nat.is_le(start,at),Nat.is_lt(at,Nat.add(start,1000n)))
  Bool.and(ordered,Bool.and(opening,Bool.or(exact,Nat.is_lt(start,end))))
