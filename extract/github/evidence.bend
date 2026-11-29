import Base
import ../readers/github/evidence.bend as E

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
    +step: U32, +status: String, +conclusion: String, +start: Nat, +end: Nat, +log: String, command: String & String) -> E.Projection:
  match command:
    case (program,action):
      +valid = Bool.and(E.identifier(job),U32.is_gt(step,0))
      +started = E.known_clock(Bool.not(String.eq(conclusion,"skipped")),start)
      +completed = E.known_clock(Bool.and(E.terminal(status),E.ordered(started,end)),end)
      +step_text = Nat.show(U32.to_nat(step))
      +identity = String.concat([E.attempt_key(run,attempt),":",job,":",step_text])
      Bool.pick(E.Projection,valid,E.projection("github_actions_step",repo,identity,Nat.max(started,completed),[
        E.string("runId",run),E.string("attempt",Nat.show(U32.to_nat(attempt))),E.string("jobId",job),E.string("headSha",head),
        E.number("stepNumber",U32.to_nat(step)),E.optional("status",E.source_status(status)),
        E.optional("conclusion",E.source_conclusion(conclusion,E.terminal(status))),
        E.clock("startedMs",started),E.clock("completedMs",completed),E.optional("program",program),E.optional("action",action),
        E.string("logCoverage",log)]),E.Rejected{})

def step(repo: String, run: String, attempt: U32, job: String, head: String, number: U32,
    status: String, conclusion: String, start: Nat, end: Nat, log: String, script: String) -> E.Projection:
  step_fields(repo,run,attempt,job,head,number,status,conclusion,start,end,log,shell(script))

def retry_log(+status: U32, invalid: Bool) -> Bool:
  Bool.and(Bool.not(invalid),Bool.or(U32.is_eq(status,0),U32.is_ge(status,500)))
