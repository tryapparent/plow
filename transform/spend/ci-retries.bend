import Base
import ../runtime/json.bend as W
import ../activity-spans.bend as Sort
import ../overview/activity-input.bend as Clocks

type Attempt is Data:
  Attempt{repo: String, workflow: String, run: String, head: String, number: Nat, outcome: String, at: Nat}

type AttemptSlot is Data:
  Missing{}
  Observed{attempt: Attempt}
  Conflict{}

type Run is Data:
  Run{repo: String, workflow: String, id: String, firstFailure: Nat, lastSuccess: Nat, recoveredAt: Nat}

type Group is Data:
  Group{repo: String, workflow: String, count: Nat, exampleRun: String, failedAttempt: Nat, recoveredAt: Nat}

type Report is Data:
  Report{partial: Bool, conflicts: Nat, missingClocks: Nat, groups: List<&2,Group>}

type RunEvidence is Data:
  RunEvidence{runs: Map<&2,Run>, conflicts: Nat, missingClocks: Nat}

def key(repo: String, run: String, attempt: Nat) -> String:
  W.key(repo,W.key(run,Nat.show(attempt)))

def equivalent(+workflow: String, +head: String, +status: String, other: Attempt) -> Bool:
  match other:
    case Attempt{_,prior_workflow,_,prior_head,_,prior_status,_}:
      Bool.and(String.eq(workflow,prior_workflow),Bool.and(String.eq(head,prior_head),String.eq(status,prior_status)))

def completion(attempt: Attempt) -> Nat:
  match attempt:
    case Attempt{_,_,_,_,_,_,at}: at

def merge(prior: AttemptSlot, +next: Attempt) -> AttemptSlot:
  match prior next:
    case Missing{} next: Observed{next}
    case Observed{+old} Attempt{repo,+workflow,run,+head,number,+status,+at}:
      Bool.pick(AttemptSlot,equivalent(workflow,head,status,old),
        Observed{Attempt{repo,workflow,run,head,number,status,
          Nat.max(at,completion(old))}},Conflict{})
    case _ _: Conflict{}

def keep_attempt(slot: Map<&2,AttemptSlot> & AttemptSlot, +id: String, observation: Attempt) -> Map<&2,AttemptSlot>:
  match slot:
    case (table,prior): Map.set(&2,AttemptSlot,table,id,merge(prior,observation))

def add_attempt(valid: Bool, +observation: Attempt, table: Map<&2,AttemptSlot>) -> Map<&2,AttemptSlot>:
  match valid observation:
    case True{} Attempt{+repo,workflow,+run,head,+number,outcome,at}:
      +id = key(repo,run,number)
      keep_attempt(Map.get(AttemptSlot,Missing{},table,id),id,Attempt{repo,workflow,run,head,number,outcome,at})
    case _ _: table

def decode(+row: W.Value, +from: Nat, +cutoff: Nat, table: Map<&2,AttemptSlot>) -> Map<&2,AttemptSlot>:
  +repo = W.field(row,"repository")
  +workflow = W.field(row,"workflowId")
  +run = W.field(row,"runId")
  +head = W.field(row,"headSha")
  +outcome = W.field(row,"conclusion")
  +number = Clocks.value(Nat.read(W.field(row,"attempt")))
  +at = Clocks.clock(row,"lastJobCompletedMs")
  identity = Bool.and(W.named(repo),Bool.and(W.named(workflow),Bool.and(W.named(run),Nat.is_eq(String.length(head),40n))))
  terminal = Bool.and(String.eq(W.field(row,"status"),"completed"),Bool.or(String.eq(outcome,"failure"),String.eq(outcome,"success")))
  within = Bool.or(Nat.is_eq(at,0n),Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff)))
  add_attempt(Bool.and(identity,Bool.and(Bool.and(terminal,within),Nat.is_gt(number,0n))),
    Attempt{repo,workflow,run,head,number,outcome,at},table)

def read(rows: List<&2,W.Value>, +from: Nat, +cutoff: Nat, table: Map<&2,AttemptSlot>) -> Map<&2,AttemptSlot>:
  match rows:
    case []: table
    case +row <> rest:
      +record = W.at(row,"record")
      +source = W.field(W.at(W.at(row,"reference"),"labels"),"plow_source")
      +valid = Bool.and(String.eq(source,"github_history"),String.eq(W.field(record,"kind"),"github_actions_attempt"))
      read(rest,from,cutoff,decode(Bool.pick(W.Value,valid,record,W.NullValue{}),from,cutoff,table))

def merge_run(prior: Run, observation: Attempt) -> Run:
  match prior observation:
    case Run{repo,workflow,id,+failed,+passed,+when} Attempt{_,_,_,_,+number,"failure",_}:
      Run{repo,workflow,id,Bool.pick(Nat,Nat.is_eq(failed,0n),number,Nat.min(failed,number)),passed,when}
    case Run{repo,workflow,id,failed,+passed,+when} Attempt{_,_,_,_,+number,"success",at}:
      Run{repo,workflow,id,failed,Nat.max(number,passed),Bool.pick(Nat,Nat.is_gt(number,passed),at,when)}
    case prior _: prior

def keep_run(slot: Map<&2,Run> & Run, +id: String, observation: Attempt) -> Map<&2,Run>:
  match slot:
    case (table,prior): Map.set(&2,Run,table,id,merge_run(prior,observation))

def add_run(+observation: Attempt, table: Map<&2,Run>) -> Map<&2,Run>:
  match observation:
    case Attempt{+repo,+workflow,+run,+head,number,status,at}:
      +id = W.key(repo,W.key(workflow,W.key(run,head)))
      keep_run(Map.get(Run,Run{repo,workflow,run,0n,0n,0n},table,id),id,
        Attempt{repo,workflow,run,head,number,status,at})

def runs(slots: List<&2,AttemptSlot>, state: RunEvidence) -> RunEvidence:
  match slots state:
    case [] state: state
    case Observed{Attempt{_,_,_,_,_,_,0n}} <> rest RunEvidence{table,conflicts,missing}:
      runs(rest,RunEvidence{table,conflicts,Nat.add(missing,1n)})
    case Observed{attempt} <> rest RunEvidence{table,conflicts,missing}:
      runs(rest,RunEvidence{add_run(attempt,table),conflicts,missing})
    case Conflict{} <> rest RunEvidence{table,conflicts,missing}:
      runs(rest,RunEvidence{table,Nat.add(conflicts,1n),missing})
    case _ <> rest state: runs(rest,state)

def group_key(repo: String, workflow: String) -> String:
  W.key(repo,workflow)

def add_group(slot: Map<&2,Group> & Group, id: String, example: Group) -> Map<&2,Group>:
  match slot example:
    case (table,Group{repo,workflow,n,+prior_run,+prior_fail,+prior_at}) Group{_,_,_,+run,+failed,+at}:
      +newest = Bool.pick(Bool,Nat.is_eq(at,prior_at),String.is_lt(run,prior_run),Nat.is_gt(at,prior_at))
      Map.set(&2,Group,table,id,Group{repo,workflow,Nat.add(n,1n),Bool.pick(String,newest,run,prior_run),
        Bool.pick(Nat,newest,failed,prior_fail),Nat.max(at,prior_at)})

def recover(valid: Bool, +run: Run, table: Map<&2,Group>) -> Map<&2,Group>:
  match valid run:
    case True{} Run{+repo,+workflow,id,failed,_,at}:
      +key = group_key(repo,workflow)
      add_group(Map.get(Group,Group{repo,workflow,0n,"",0n,0n},table,key),key,Group{repo,workflow,1n,id,failed,at})
    case _ _: table

def group(rows: List<&2,Run>, table: Map<&2,Group>) -> Map<&2,Group>:
  match rows:
    case []: table
    case Run{repo,workflow,id,+failed,+passed,at} <> rest:
      +recovered = Bool.and(Nat.is_gt(failed,0n),Nat.is_gt(passed,failed))
      group(rest,recover(recovered,Run{repo,workflow,id,failed,passed,at},table))

def earlier(a: Group, b: Group) -> Bool:
  match a b:
    case Group{r,w,+n,_,_,_} Group{s,x,+m,_,_,_}:
      Bool.pick(Bool,Nat.is_eq(n,m),String.is_lt(group_key(r,w),group_key(s,x)),Nat.is_gt(n,m))

def keep_group(include: Bool, item: Group, tail: List<&2,Group>) -> List<&2,Group>:
  match include:
    case True{}: item <> tail
    case False{}: tail

def recurring(rows: List<&2,Group>) -> List<&2,Group>:
  match rows:
    case []: []
    case Group{repo,workflow,+n,example,failed,at} <> rest:
      keep_group(Nat.is_gt(n,1n),Group{repo,workflow,n,example,failed,at},recurring(rest))

def report(state: RunEvidence, partial: Bool) -> Report:
  match state:
    case RunEvidence{table,+conflicts,+missing}: Report{Bool.or(partial,Nat.is_gt(Nat.add(conflicts,missing),0n)),conflicts,missing,
      Sort.sort(~Group,~earlier,recurring(Map.values(&2,Group,group(Map.values(&2,Run,table),Map.new(&2,Group)))))}

def evaluate(from: Nat, cutoff: Nat, partial: Bool, rows: List<&2,W.Value>) -> Report:
  report(runs(Map.values(&2,AttemptSlot,read(rows,from,cutoff,Map.new(&2,AttemptSlot))),
    RunEvidence{Map.new(&2,Run),0n,0n}),partial)
