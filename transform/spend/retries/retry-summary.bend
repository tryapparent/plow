import Base
import ../../runtime/json.bend as W
import ../../activity-spans.bend as Sort
import ./retry-investigation.bend as Investigation

type Totals is Data:
  Totals{matched: Nat, priced: Nat, amount: Nat, runs: Map<&2,Bool>}

type Workflow is Data:
  Workflow{repository: String, workflow: String, totals: Totals}

type Exclusion is Data:
  Exclusion{reason: String, count: Nat}

type Coverage is Data:
  Coverage{observed: Nat, priced: Nat, ambiguous: Nat, exclusions: Map<&2,Exclusion>}

type Summary is Data:
  Summary{exactActions: Nat, knownTargets: Nat, totals: Totals, workflows: List<&2,Workflow>, coverage: Coverage}

type Accumulator is Data:
  Accumulator{exactActions: Nat, knownTargets: Nat, totals: Totals, workflows: Map<&2,Workflow>}

def zero() -> Totals:
  Totals{0n,0n,0n,Map.new(&2,Bool)}

def add(totals: Totals, amount: Maybe<&2,Nat>, run: String) -> Totals:
  match totals amount:
    case Totals{matched,priced,cost,runs} Some{value}:
      Totals{Nat.add(matched,1n),Nat.add(priced,1n),Nat.add(cost,value),Map.set(&2,Bool,runs,run,True{})}
    case Totals{matched,priced,cost,runs} None{}:
      Totals{Nat.add(matched,1n),priced,cost,Map.set(&2,Bool,runs,run,True{})}

def add_workflow(found: Map<&2,Workflow> & Workflow, key: String, run: String, amount: Maybe<&2,Nat>) -> Map<&2,Workflow>:
  match found:
    case (table,Workflow{repo,workflow,totals}): Map.set(&2,Workflow,table,key,Workflow{repo,workflow,add(totals,amount,run)})

def update(link: Investigation.Link, current: Accumulator) -> Accumulator:
  match link current:
    case Investigation.Unlinked{"no_reconciled_request"} current: current
    case Investigation.Unlinked{"no_exact_action"} current: current
    case Investigation.Unlinked{"unknown_literal_target"} Accumulator{exact,targets,totals,workflows}:
      Accumulator{Nat.add(exact,1n),targets,totals,workflows}
    case Investigation.Unlinked{_} Accumulator{exact,targets,totals,workflows}:
      Accumulator{Nat.add(exact,1n),Nat.add(targets,1n),totals,workflows}
    case Investigation.Link{+repo,+workflow,+run,_,+amount,_} Accumulator{exact,targets,totals,workflows}:
      +key = W.key(repo,workflow)
      Accumulator{Nat.add(exact,1n),Nat.add(targets,1n),add(totals,amount,W.key(repo,run)),
        add_workflow(Map.get(Workflow,Workflow{repo,workflow,zero()},workflows,key),key,run,amount)}

def increment(found: Map<&2,Exclusion> & Exclusion, +reason: String) -> Map<&2,Exclusion>:
  match found:
    case (counts,Exclusion{_,count}): Map.set(&2,Exclusion,counts,reason,Exclusion{reason,Nat.add(count,1n)})

def exclusion(link: Investigation.Link, counts: Map<&2,Exclusion>) -> Map<&2,Exclusion>:
  match link:
    case Investigation.Unlinked{+reason}: increment(Map.get(Exclusion,Exclusion{reason,0n},counts,reason),reason)
    case _: counts

def priced_increment(priced: Bool) -> Nat:
  match priced:
    case True{}: 1n
    case False{}: 0n

def earlier(a: Workflow, b: Workflow) -> Bool:
  match a b:
    case Workflow{repo,workflow,_} Workflow{other_repo,other_workflow,_}:
      String.is_lt(W.key(repo,workflow),W.key(other_repo,other_workflow))

def finished(state: Accumulator, coverage: Coverage) -> Summary:
  match state:
    case Accumulator{exact,targets,totals,workflows}:
      Summary{exact,targets,totals,Sort.sort(~Workflow,~earlier,Map.values(&2,Workflow,workflows)),coverage}

def accumulate(rows: List<&2,Investigation.Receipt>, state: Accumulator, coverage: Coverage) -> Summary:
  match rows coverage:
    case [] coverage: finished(state,coverage)
    case Investigation.Receipt{_,_,None{},_} <> rest coverage:
      accumulate(rest,state,coverage)
    case Investigation.Receipt{_,_,Some{has_price},+link} <> rest Coverage{observed,priced,ambiguous,counts}:
      accumulate(rest,update(link,state),
        Coverage{Nat.add(observed,1n),Nat.add(priced,priced_increment(has_price)),ambiguous,exclusion(link,counts)})

def summarize(rows: List<&2,Investigation.Receipt>, ambiguous: Nat) -> Summary:
  accumulate(rows,Accumulator{0n,0n,zero(),Map.new(&2,Workflow)},Coverage{0n,0n,ambiguous,Map.new(&2,Exclusion)})
