import Base
import ../activity-spans.bend as S
import ../runtime/json.bend as W

type Operation is Data:
  Operation{category: String, operation: String, runtimeMs: Nat, executionCount: Nat}

type Bucket is Data:
  Bucket{bucket: String, runtimeMs: Nat}

type Decimal is Data:
  Decimal{number: String}

type WorkShare is Data:
  WorkShare{denominatorMs: Maybe<&2,Nat>, measuredMs: Maybe<&2,Nat>, gapMs: Maybe<&2,Nat>,
    buckets: List<&2,Bucket>, ratio: Maybe<&2,Decimal>, measuredThreadCount: Nat}

type Share is Data:
  Share{provider: Nat, admission: Nat, threads: Nat, shareWhole: Nat, shareRemainder: Nat}

type Score is Data:
  Score{providerRun: Nat, providerTotal: Nat, admission: Nat}

def category_for(category: String, operation: String) -> String:
  match category operation:
    case "Provider" "Provider run": "Provider run"
    case "Provider" "Command execution": "Command execution"
    case "Provider" _: "Tool activity"
    case _ _: category

def increment(found: Map<&2,Operation> & Operation, key: String, ms: Nat) -> Map<&2,Operation>:
  match found:
    case (table,Operation{category,operation,total,count}):
      Map.set(&2,Operation,table,key,Operation{category,operation,Nat.add(total,ms),Nat.add(count,1n)})

def tally(spans: List<&2,S.Span>, table: Map<&2,Operation>) -> Map<&2,Operation>:
  match spans:
    case []: table
    case S.Span{a,b,source_category,+operation,_} <> rest:
      +category = category_for(source_category,operation)
      +key = W.key(category,operation)
      tally(rest,increment(Map.get(Operation,Operation{category,operation,0n,0n},table,key),key,Nat.sub(b,a)))

def tally_threads(threads: List<&2,S.Thread>, table: Map<&2,Operation>) -> Map<&2,Operation>:
  match threads:
    case []: table
    case S.Thread{_,spans} <> rest: tally_threads(rest,tally(spans,table))

def precedes(x: Operation, y: Operation) -> Bool:
  match x y:
    case Operation{+c,o,+a,_} Operation{+d,p,+b,_}:
      +names = Bool.pick(Bool,String.eq(c,d),String.is_lt(o,p),String.is_lt(c,d))
      Bool.or(Nat.is_gt(a,b),Bool.and(Nat.is_eq(a,b),names))

def operations(threads: List<&2,S.Thread>) -> List<&2,Operation>:
  S.sort(~Operation,~precedes,Map.values(&2,Operation,tally_threads(threads,Map.new(&2,Operation))))

def add_part(+work: Nat, wait: Nat, total: Nat, current: Share, part: Nat & Nat) -> Share:
  match current:
    case Share{provider,admission,threads,whole,fraction}:
      match part:
        case (units,remainder):
          +extra = Nat.div(Nat.mul(remainder,1000000n),total)
          Share{Nat.add(provider,work),Nat.add(admission,wait),1n+threads,Nat.add(whole,units),Nat.add(fraction,extra)}

def add_measured(run: Nat, work: Nat, wait: Nat, +total: Nat, current: Share) -> Share:
  match total:
    case 0n: current
    case 1n+rest:
      +count = Nat.add(1n,rest)
      add_part(work,wait,count,current,Nat.divmod(Nat.mul(run,1000000n),count))

def score(spans: List<&2,S.Span>, current: Score) -> Score:
  match spans current:
    case [] _: current
    case S.Span{a,b,+kind,operation,_} <> rest Score{run,work,wait}:
      +ms = Nat.sub(b,a)
      +provider = String.eq(kind,"Provider")
      +provider_run = Bool.and(provider,String.eq(operation,"Provider run"))
      score(rest,Score{Nat.add(run,Bool.pick(Nat,provider_run,ms,0n)),
        Nat.add(work,Bool.pick(Nat,provider,ms,0n)),
        Nat.add(wait,Bool.pick(Nat,String.eq(kind,"T3 admission"),ms,0n))})

def add(result: Score, current: Share) -> Share:
  match result:
    case Score{run,+work,+wait}: add_measured(run,work,wait,Nat.add(work,wait),current)

def sum_shares(threads: List<&2,S.Thread>, share: Share) -> Share:
  match threads:
    case []: share
    case S.Thread{_,spans} <> rest:
      sum_shares(rest,add(score(spans,Score{0n,0n,0n}),share))

def outside(rows: List<&2,Operation>, +total: Nat) -> Nat:
  match rows:
    case []: total
    case Operation{category,_,ms,_} <> rest:
      outside(rest,Nat.add(total,Bool.pick(Nat,String.eq(category,"Outside runs"),ms,0n)))

def decimal(+units: Nat) -> Decimal:
  +scale = Nat.mul(1000000n,1000000n)
  +whole = Nat.div(units,scale)
  +remainder = Nat.mod(units,scale)
  Decimal{String.concat([Nat.show(whole),".",String.drop(Nat.show(Nat.add(scale,remainder)),1n)])}

def mean(part: Nat & Nat, remainder: Nat, +threads: Nat) -> Decimal:
  match part:
    case (whole,rest):
      +scaled = Nat.add(Nat.mul(rest,1000000n),remainder)
      decimal(Nat.add(Nat.mul(whole,1000000n),Nat.div(Nat.add(scaled,Nat.div(threads,2n)),threads)))

def share_ratio(threads: Nat, whole: Nat, remainder: Nat) -> Maybe<&2,Decimal>:
  match threads:
    case 0n: None{}
    case 1n+rest:
      +count = Nat.add(1n,rest)
      Some{mean(Nat.divmod(whole,count),remainder,count)}

def build(share: Share, +gap: Nat) -> WorkShare:
  match share:
    case Share{+provider,+admission,+threads,whole,remainder}:
      +measured = Nat.add(provider,admission)
      +total = Nat.add(measured,gap)
      +known = Nat.is_gt(total,0n)
      +denominator = Bool.pick(Maybe<&2,Nat>,known,Some{total},None{})
      +measured_ms = Bool.pick(Maybe<&2,Nat>,known,Some{measured},None{})
      +gap_ms = Bool.pick(Maybe<&2,Nat>,known,Some{gap},None{})
      +fraction = share_ratio(threads,whole,remainder)
      +buckets = Bool.pick(List<&2,Bucket>,known,
        [Bucket{"Provider",provider},Bucket{"T3 admission",admission},Bucket{"Outside runs",gap}],[])
      WorkShare{denominator,measured_ms,gap_ms,buckets,fraction,threads}

def work_share(threads: List<&2,S.Thread>, rows: List<&2,Operation>) -> WorkShare:
  build(sum_shares(threads,Share{0n,0n,0n,0n,0n}),outside(rows,0n))
