import Base
import ./trend.bend as T

type Run is Data:
  Run{created: Nat, id: String, sample: Maybe<&2,Nat>}

type Cohort is Data:
  Cohort{firstRank: Nat, lastRank: Nat, observedRuns: Nat, measuredRuns: Nat, unmeasuredRuns: Nat, medianMs: Maybe<&2,Nat>}

def newer(left: Run, right: Run) -> Bool:
  match left right:
    case Run{+a,id,_} Run{+b,other,_}:
      Bool.or(Nat.is_gt(a,b),Bool.and(Nat.is_eq(a,b),String.is_lt(other,id)))

def summarize(+first: Nat, +count: Nat, +samples: List<&2,Nat>) -> Cohort:
  +measured = List.length(&2,Nat,samples)
  Cohort{first,Nat.sub(Nat.add(first,count),1n),count,measured,Nat.sub(count,measured),T.median(measured,samples)}

def finish(first: Nat, count: Nat, samples: List<&2,Nat>) -> List<&2,Cohort>:
  match count:
    case 0n: []
    case 1n+n: [summarize(first,1n+n,samples)]

def rows(runs: List<&2,Run>, remaining: Nat, +first: Nat, samples: List<&2,Nat>) -> List<&2,Cohort>:
  match runs:
    case []: finish(first,Nat.sub(10n,remaining),samples)
    case Run{_,_,sample} <> tail:
      match remaining:
        case 0n: []
        case 1n+n:
          match n:
            case 0n:
              summarize(first,10n,T.with_sample(sample,samples)) <> rows(tail,10n,Nat.add(first,10n),[])
            case 1n+m: rows(tail,1n+m,first,T.with_sample(sample,samples))

def report(runs: List<&2,Run>) -> List<&2,Cohort>:
  rows(List.sort(~Run,~newer,runs),10n,1n,[])
