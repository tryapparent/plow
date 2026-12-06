import Base
import ../../runtime/json.bend as W
import ./native-dispatch.bend as Dispatch

type Merge is Data:
  Merge{repository: String, prNumber: String, mergedMs: Nat}

type MergeTrigger is Data:
  MergeTrigger{seen: List<&2,Merge>, remainder: List<&2,String>, batches: List<&2,List<&2,String>>}

type Score is Data:
  Score{repository: String, preceding: String, plant: Maybe<&2,Nat>, quality: Nat}

def qualified(scores: List<&2,Score>, +repository: String) -> Bool:
  match scores:
    case []: False{}
    case Score{repo,"50",Some{plant},quality} <> rest:
      Bool.pick(Bool,String.eq(repo,repository),
        Bool.and(Nat.is_lt(plant,5000n),Nat.is_gt(quality,7500n)),qualified(rest,repository))
    case _ <> rest: qualified(rest,repository)

def delivery(report: MergeTrigger, allowed: Bool) -> MergeTrigger:
  match report allowed:
    case MergeTrigger{seen,remainder,_} False{}: MergeTrigger{seen,remainder,[]}
    case report True{}: report

def earlier(a: Merge, b: Merge) -> Bool:
  match a b:
    case Merge{_,number,+at} Merge{_,other,+then}:
      Bool.pick(Bool,Nat.is_eq(at,then),String.is_lt(number,other),Nat.is_lt(at,then))

def remember(keep: Bool, row: Merge, number: String, seen: Map<&2,Merge>) -> Map<&2,Merge>:
  match keep:
    case True{}: Map.set(&2,Merge,seen,number,row)
    case False{}: seen

def rebuild(rows: List<&2,Merge>, +start: Nat, seen: Map<&2,Merge>) -> Map<&2,Merge>:
  match rows:
    case []: seen
    case Merge{repo,+number,+at} <> tail:
      rebuild(tail,start,remember(Nat.is_ge(at,start),Merge{repo,number,at},number,seen))

def admit_row(found: Map<&2,Merge> & Bool, eligible: Bool, row: Merge, +number: String,
    recent: List<&2,String>) -> Map<&2,Merge> & List<&2,String>:
  match found eligible:
    case Tuple{seen,False{}} True{}: (Map.set(&2,Merge,seen,number,row),number <> recent)
    case Tuple{seen,_} _: (seen,recent)

def admit(rows: List<&2,Merge>, +repository: String, +enabled: Nat, +cutoff: Nat,
    state: Map<&2,Merge> & List<&2,String>) -> Map<&2,Merge> & List<&2,String>:
  match rows state:
    case [] Tuple{seen,recent}: (seen,List.reverse(&2,String,recent))
    case Merge{+repo,+number,+at} <> tail Tuple{seen,recent}:
      +eligible = Bool.and(String.eq(repo,repository),Bool.and(Nat.is_ge(at,enabled),Nat.is_lt(at,cutoff)))
      admit(tail,repository,enabled,cutoff,admit_row(Map.has(&2,Merge,seen,number),eligible,Merge{repo,number,at},number,recent))

def batches(rows: List<&2,String>, seen: List<&2,Merge>, output: List<&2,List<&2,String>>) -> MergeTrigger:
  match rows:
    case a <> b <> c <> d <> e <> tail:
      batches(tail,seen,[a,b,c,d,e] <> output)
    case rest: MergeTrigger{seen,rest,List.reverse(&2,List<&2,String>,output)}

def plan(admitted: Map<&2,Merge> & List<&2,String>, remainder: List<&2,String>) -> MergeTrigger:
  match admitted:
    case (current,new):
      batches(List.append(&2,String,remainder,new),Map.values(&2,Merge,current),[])

def trigger(+repository: String, enabled: Nat, start: Nat, cutoff: Nat, previous: List<&2,Merge>,
    remainder: List<&2,String>, rows: List<&2,Merge>, scores: List<&2,Score>, covered: Bool) -> MergeTrigger:
  +seen = rebuild(previous,start,Map.new(&2,Merge))
  +report = plan(admit(List.sort(~Merge,~earlier,rows),repository,enabled,cutoff,(seen,[])),remainder)
  delivery(report,Bool.and(covered,qualified(scores,repository)))


def recover_dispatch(scope: String, session: String, batch: String, from: Nat, cutoff: Nat, partial: Bool,
    rows: List<&2,W.InputRow>) -> Dispatch.Recovery:
  Dispatch.recover(scope,session,batch,from,cutoff,partial,rows)
