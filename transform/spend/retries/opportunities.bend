import Base
import ../../runtime/json.bend as W
import ../../activity-spans.bend as Sort
import ../ci-retries.bend as CI
import ./retry-investigation.bend as Investigation
import ./retry-summary.bend as Summary

type Candidate is Data:
  Candidate{recovery: CI.Group, matched: Nat, priced: Nat, pricedRuns: Nat, estimate: Maybe<&2,Nat>}

type Ranking is Data:
  Ranking{unverifiedRuns: Nat, ambiguousRequests: Nat, candidates: List<&2,Candidate>}

def latest(episodes: List<&2,Investigation.Episode>, prior: Maybe<&2,Investigation.Episode>) -> Maybe<&2,Investigation.Episode>:
  match episodes:
    case []: prior
    case episode <> rest: latest(rest,Some{episode})

def add_recovery(episode: Maybe<&2,Investigation.Episode>, +repo: String, +workflow: String, run: String,
    table: Map<&2,CI.Group>) -> Map<&2,CI.Group>:
  match episode:
    case None{}: table
    case Some{Investigation.Episode{CI.Receipt{failed,_,_},CI.Receipt{_,recovered,_},_}}:
      +key = CI.group_key(repo,workflow)
      CI.add_group(Map.get(CI.Group,CI.Group{repo,workflow,0n,"",0n,0n},table,key),key,
        CI.Group{repo,workflow,1n,run,failed,recovered})

type Inventory is Data:
  Inventory{groups: Map<&2,CI.Group>, unverified: Nat}

def inventory(rows: List<&2,Investigation.PreparedRun>, state: Inventory) -> Inventory:
  match rows state:
    case [] state: state
    case Investigation.PreparedRun{repo,workflow,run,_,episodes} <> rest Inventory{groups,unverified}:
      inventory(rest,Inventory{add_recovery(latest(episodes,None{}),repo,workflow,run,groups),unverified})
    case Investigation.Unavailable{_} <> rest Inventory{groups,unverified}:
      inventory(rest,Inventory{groups,Nat.add(unverified,1n)})

type PricedRuns is Data:
  PricedRuns{workflow: Map<&2,Nat>, seen: Map<&2,Bool>}

def increment(found: Map<&2,Nat> & Nat, key: String) -> Map<&2,Nat>:
  match found:
    case (table,count): Map.set(&2,Nat,table,key,Nat.add(count,1n))

def enter_priced_run(value: Map<&2,Bool> & Bool, run_key: String, +workflow_key: String, table: Map<&2,Nat>) -> PricedRuns:
  match value:
    case (seen,True{}): PricedRuns{table,seen}
    case (seen,False{}):
      PricedRuns{increment(Map.get(Nat,0n,table,workflow_key),workflow_key),
        Map.set(&2,Bool,seen,run_key,True{})}

def priced_runs(rows: List<&2,Investigation.Receipt>, state: PricedRuns) -> Map<&2,Nat>:
  match rows state:
    case [] PricedRuns{counts,_}: counts
    case Investigation.Receipt{_,_,_,Investigation.Link{+repo,workflow,run,_,Some{_},_}} <> rest PricedRuns{counts,seen}:
      +key = Investigation.run_key(repo,run)
      priced_runs(rest,enter_priced_run(Map.get(Bool,False{},seen,key),key,CI.group_key(repo,workflow),counts))
    case _ <> rest state: priced_runs(rest,state)

def workflow_totals(rows: List<&2,Summary.Workflow>, table: Map<&2,Summary.Totals>) -> Map<&2,Summary.Totals>:
  match rows:
    case []: table
    case Summary.Workflow{repo,workflow,totals} <> rest:
      workflow_totals(rest,Map.set(&2,Summary.Totals,table,CI.group_key(repo,workflow),totals))

def optional_estimate(priced: Nat, amount: Nat) -> Maybe<&2,Nat>:
  match priced:
    case 0n: None{}
    case _: Some{amount}

def priced_candidate(group: CI.Group, found: Map<&2,Summary.Totals> & Summary.Totals, priced_runs: Nat) -> Candidate:
  match found:
    case (_,Summary.Totals{matched,+n,amount,_}):
      Candidate{group,matched,n,priced_runs,optional_estimate(n,amount)}

def candidate(group: CI.Group, found: Map<&2,Summary.Totals> & Summary.Totals, priced: Map<&2,Nat> & Nat) -> Candidate:
  match priced:
    case (_,count): priced_candidate(group,found,count)

def candidates(rows: List<&2,CI.Group>, +table: Map<&2,Summary.Totals>, +priced: Map<&2,Nat>) -> List<&2,Candidate>:
  match rows:
    case []: []
    case CI.Group{+repo,+workflow,n,run,failed,at} <> rest:
      +key = CI.group_key(repo,workflow)
      candidate(CI.Group{repo,workflow,n,run,failed,at},Map.get(Summary.Totals,Summary.zero(),table,key),
        Map.get(Nat,0n,priced,key)) <> candidates(rest,table,priced)

def before(a: Candidate, b: Candidate) -> Bool:
  match a b:
    case Candidate{first,_,_,_,Some{+cost}} Candidate{second,_,_,_,Some{+other}}:
      Bool.pick(Bool,Nat.is_eq(cost,other),CI.earlier(first,second),Nat.is_gt(cost,other))
    case Candidate{_,_,_,_,Some{_}} Candidate{_,_,_,_,None{}}: True{}
    case Candidate{_,_,_,_,None{}} Candidate{_,_,_,_,Some{_}}: False{}
    case Candidate{first,_,_,_,None{}} Candidate{second,_,_,_,None{}}: CI.earlier(first,second)

def rank(state: Inventory, summary: Summary.Summary, priced: Map<&2,Nat>, ambiguous: Nat) -> Ranking:
  match state summary:
    case Inventory{groups,unknown} Summary.Summary{_,_,_,workflows,_}:
      Ranking{unknown,ambiguous,Sort.sort(~Candidate,~before,candidates(CI.recurring(Map.values(&2,CI.Group,groups)),
        workflow_totals(workflows,Map.new(&2,Summary.Totals)),priced))}

def evaluate(runs: Map<&2,Investigation.PreparedRun>, summary: Summary.Summary, links: List<&2,Investigation.Receipt>, ambiguous: Nat) -> Ranking:
  rank(inventory(Map.values(&2,Investigation.PreparedRun,runs),Inventory{Map.new(&2,CI.Group),0n}),
    summary,priced_runs(links,PricedRuns{Map.new(&2,Nat),Map.new(&2,Bool)}),ambiguous)
