import Base
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes
import ../evidence.bend as E

import ./jobs.bend as J

def cohort(repo: String, workflow: String, path: String, event: String, branch: String) -> Bool:
  Bool.and(String.eq(repo,"tryapparent/plow"),Bool.and(String.eq(workflow,"434142952"),
    Bool.and(String.eq(path,".github/workflows/repository-policy.yml"),
      Bool.and(String.eq(event,"push"),String.eq(branch,"main")))))

def native_compile_step(job: String, step: String) -> Bool:
  J.native_compile_step(job,step)

def target_job(job: J.Job) -> Bool:
  match job:
    case J.Job{_,label,_,_,_,_,_,_}: String.eq(label,"platform / platform")

def target_step(step: J.Step) -> Bool:
  match step:
    case J.Step{_,label,_,_,_,_,_,_}: String.eq(label,"Run bash platform/enablement/verify.sh")

def matching_steps(steps: List<&2,J.Step>) -> List<&2,J.Step>:
  match steps:
    case []: []
    case +step <> rest:
      +tail = matching_steps(rest)
      Bool.pick(List<&2,J.Step>,target_step(step),step <> tail,tail)

def matching_jobs(jobs: List<&2,J.Job>) -> List<&2,J.Job>:
  match jobs:
    case []: []
    case +job <> rest:
      +tail = matching_jobs(rest)
      Bool.pick(List<&2,J.Job>,target_job(job),job <> tail,tail)

def count_number(steps: List<&2,J.Step>, +number: U32) -> Nat:
  match steps:
    case []: 0n
    case J.Step{other,_,_,_,_,_,_,_} <> rest:
      Nat.add(Bool.pick(Nat,U32.is_eq(number,other),1n,0n),count_number(rest,number))

def identified_step(distinct: Bool, number: U32, stat: String, +result: String, start: Nat, +end: Nat) -> List<&1,Bytes.Bytes & Json.Val>:
  match distinct:
    case False{}: [E.string("stepEvidence","ambiguous")]
    case True{}:
      +done = E.terminal(stat)
      +begin = E.known_clock(Bool.not(String.eq(result,"skipped")),start)
      +finish = E.known_clock(Bool.and(done,E.ordered(begin,end)),end)
      [E.string("stepEvidence","identified"),E.clock("stepNumber",U32.to_nat(number)),
        E.optional("stepConclusion",E.source_conclusion(result,done)),
        E.clock("stepStartedMs",begin),E.clock("stepCompletedMs",finish)]

def step_fields(steps: List<&2,J.Step>, candidates: List<&2,J.Step>) -> List<&1,Bytes.Bytes & Json.Val>:
  match candidates:
    case [J.Step{+number,_,stat,result,start,end,_,_}]:
      unique = count_number(steps,number)
      identified_step(Bool.and(Nat.is_eq(unique,1n),U32.is_gt(number,0)),number,stat,result,start,end)
    case []: [E.string("stepEvidence","missing")]
    case _: [E.string("stepEvidence","ambiguous")]

def job_fields(jobs: List<&2,J.Job>) -> List<&1,Bytes.Bytes & Json.Val>:
  match jobs:
    case [J.Job{id,_,stat,result,created,start,end,+steps}]:
      List.append(&1,Bytes.Bytes & Json.Val,[E.string("jobEvidence","identified"),E.string("jobId",id),E.optional("jobConclusion",E.source_conclusion(result,E.terminal(stat))),
       E.clock("jobCreatedMs",created),E.clock("jobStartedMs",start),E.clock("jobCompletedMs",end)],
        step_fields(steps,matching_steps(steps)))
    case []: [E.string("jobEvidence","missing")]
    case _: [E.string("jobEvidence","ambiguous")]

def verifier_record(+repo: String, +run: String, +attempt: U32, head: String, +run_created: Nat, +created: Nat, +started: Nat,
    +updated: Nat, first: Nat, last: Nat, conclusion: String, +jobs: List<&2,J.Job>) -> E.Projection:
  +initial = U32.is_eq(attempt,1)
  +start = E.known_clock(Bool.and(initial,Bool.and(E.ordered(created,started),
    Bool.and(E.ordered(started,first),E.ordered(started,updated)))),started)
  E.projection("github_actions_platform_verifier",repo,E.attempt_key(run,attempt),run_created,
    List.append(&1,Bytes.Bytes & Json.Val,[E.string("runId",run),E.string("attempt",Nat.show(U32.to_nat(attempt))),E.string("headSha",head),
     E.string("workflowId","434142952"),E.string("event","push"),E.string("branch","main"),
     (Json.utf8("jobs"),Json.Obj{J.jobs(jobs)}),E.clock("runCreatedMs",run_created),
     E.clock("attemptCreatedMs",E.known_clock(initial,created)),E.clock("attemptStartedMs",start),
     E.clock("attemptUpdatedMs",updated),E.clock("lastJobCompletedMs",last),
     E.optional("attemptConclusion",E.source_conclusion(conclusion,True{}))],
    job_fields(matching_jobs(jobs))))
