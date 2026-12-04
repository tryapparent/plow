import Base
import 0x4eed9d7ac6ece61523d747a9d804e4f0/int.bend as Wide
import ../runtime/event.bend as E
import ../runtime/json.bend as W

type ObservedCommit is Data:
  ObservedCommit{repository: String, runId: String, attempt: String, headSha: String}

type Observation is Data:
  Observation{metric: String, category: String, activity: String, at: Nat, amount: Nat,
    reference: E.Reference, observedCommit: Maybe<&2,ObservedCommit>}

type Bucket is Data:
  Bucket{sum: Nat, count: Nat, recentSum: Nat, recentCount: Nat, current: Maybe<&2,Observation>}

type Comparison is Data:
  Comparison{recentSampleSize: Nat, priorPerObservation: Nat, recentPerObservation: Nat}

type Anomaly is Data:
  Anomaly{metric: String, category: String, activity: String, at: Nat, observed: Nat, baseline: Nat,
    sampleSize: Nat, deviationBasisPoints: Nat, reference: E.Reference, increase: Nat,
    comparison: Comparison, observedCommit: Maybe<&2,ObservedCommit>}

type Coverage is Data:
  Coverage{status: String, recentGroups: Nat, eligibleGroups: Nat}

type Evaluation is Data:
  Evaluation{coverage: Coverage, anomalies: List<&2,Anomaly>}

def revision() -> String:
  "latest-hour-prior-mean-5-samples-50-percent-v2"

def time_revision() -> String:
  "latest-hour-prior-hourly-total-5-samples-50-percent-v1"

def before_reference(a: E.Reference, b: E.Reference) -> Bool:
  match a b:
    case E.Reference{_,_,_,_,x} E.Reference{_,_,_,_,y}: String.is_lt(x,y)

def prefer(+a: Observation, +b: Observation) -> Observation:
  match a b:
    case Observation{_,_,_,+at,+amount,ref,_} Observation{_,_,_,+bt,+value,other,_}:
      +later = Bool.or(Nat.is_gt(at,bt),Bool.and(Nat.is_eq(at,bt),before_reference(ref,other)))
      Bool.pick(Observation,Bool.or(Nat.is_gt(amount,value),Bool.and(Nat.is_eq(amount,value),later)),a,b)

def current(prior: Maybe<&2,Observation>, +event: Observation) -> Maybe<&2,Observation>:
  match prior:
    case None{}: Some{event}
    case Some{old}: Some{prefer(event,old)}

def update(found: Map<&2,Bucket> & Bucket, key: String, recent: Bool, value: Nat, event: Observation) -> Map<&2,Bucket>:
  match found recent:
    case (table,Bucket{sum,count,recent_sum,recent_count,old}) True{}:
      Map.set(&2,Bucket,table,key,Bucket{sum,count,Nat.add(recent_sum,value),Nat.add(recent_count,1n),current(old,event)})
    case (table,Bucket{sum,count,recent_sum,recent_count,old}) False{}:
      Map.set(&2,Bucket,table,key,Bucket{Nat.add(sum,value),Nat.add(count,1n),recent_sum,recent_count,old})

def record(eligible: Bool, +event: Observation, recent: Bool, table: Map<&2,Bucket>) -> Map<&2,Bucket>:
  match eligible event:
    case True{} Observation{metric,category,activity,_,amount,_,_}:
      +key = W.key(metric,W.key(category,activity))
      update(Map.get(Bucket,Bucket{0n,0n,0n,0n,None{}},table,key),key,recent,amount,event)
    case _ _: table

def timed(+event: Observation, from: Nat, compare: Nat, cutoff: Nat, table: Map<&2,Bucket>) -> Map<&2,Bucket>:
  match event:
    case Observation{_,_,activity,+at,_,_,_}:
      +inside = Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff))
      record(Bool.and(inside,W.named(activity)),event,Nat.is_ge(at,compare),table)

def group(events: List<&2,Observation>, +from: Nat, +compare: Nat, +cutoff: Nat, table: Map<&2,Bucket>) -> Map<&2,Bucket>:
  match events:
    case []: table
    case event <> rest: group(rest,from,compare,cutoff,timed(event,from,compare,cutoff,table))

def max_basis_points() -> Nat:
  Nat.add(Nat.mul(4294967295n,65536n),65535n)

def bounded_basis_points(order: Cmp, ratio: Word(112n)) -> Nat:
  match order:
    case GT{}: max_basis_points()
    case _: Word.to_nat(112n,ratio)

def positive_deviation(order: Cmp, ratio: Word(112n)) -> Nat:
  match order:
    case LT{}: 0n
    case _:
      +difference = Word.sub(112n,ratio,Wide.Int.bits(112n,10000n))
      bounded_basis_points(Word.cmp(112n,difference,Wide.Int.bits(112n,max_basis_points())),difference)

# Two 48-bit Nat factors and the 10,000 scale fit in 112 bits.
# Floor the ratio before subtracting the baseline and cap only the published result.
def deviation_basis_points(observed: Nat, multiplier: Nat, baseline_sum: Nat) -> Nat:
  match baseline_sum:
    case 0n: 0n
    case 1n+n:
      scaled = Word.mul(112n,Wide.Int.bits(112n,observed),Wide.Int.bits(112n,multiplier))
      +ratio = Wide.Int.div(112n,False{},Word.mul(112n,scaled,Wide.Int.bits(112n,10000n)),
        Wide.Int.bits(112n,Nat.add(n,1n)))
      positive_deviation(Word.cmp(112n,ratio,Wide.Int.bits(112n,10000n)),ratio)

def qualify(eligible: Bool, event: Observation, +observed: Nat, +baseline_sum: Nat, divisor: Nat, n: Nat,
    bps: Nat, comparison: Comparison, prior: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match eligible event:
    case True{} Observation{metric,category,activity,at,_,reference,commit}:
      +baseline = Nat.div(baseline_sum,divisor)
      Anomaly{metric,category,activity,at,observed,baseline,n,bps,reference,Nat.sub(observed,baseline),comparison,commit} <> prior
    case _ _: prior

def compare_observation(+prior_hours: Nat, +event: Observation, +sum: Nat, +count: Nat, +recent_sum: Nat, +recent_count: Nat,
    prior: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match event:
    case Observation{_,_,_,_,value,_,_}:
      +by_total = Nat.is_gt(prior_hours,0n)
      +observed = Bool.pick(Nat,by_total,recent_sum,value)
      +divisor = Bool.pick(Nat,by_total,prior_hours,count)
      +bps = deviation_basis_points(observed,divisor,sum)
      compare : Comparison = Comparison{recent_count,Nat.div(sum,count),Nat.div(recent_sum,recent_count)}
      qualify(Nat.is_ge(bps,5000n),event,observed,sum,divisor,count,bps,compare,prior)

type Selection is Data:
  Selection{recent: Nat, eligible: Nat, anomalies: List<&2,Anomaly>}

def compare_if(eligible: Bool, prior_hours: Nat, event: Observation, sum: Nat, count: Nat, recent_sum: Nat,
    recent_count: Nat, out: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match eligible:
    case True{}: compare_observation(prior_hours,event,sum,count,recent_sum,recent_count,out)
    case False{}: out

def select(buckets: List<&2,Bucket>, +complete: Bool, +prior_hours: Nat, +recent: Nat, +eligible: Nat, out: List<&2,Anomaly>) -> Selection:
  match buckets:
    case []: Selection{recent,eligible,out}
    case Bucket{+sum,+count,recent_sum,recent_count,Some{event}} <> tail:
      +comparable = Bool.and(complete,Bool.and(Nat.is_ge(count,5n),Nat.is_gt(sum,0n)))
      select(tail,complete,prior_hours,Nat.add(recent,1n),Nat.add(eligible,Bool.pick(Nat,comparable,1n,0n)),
        compare_if(comparable,prior_hours,event,sum,count,recent_sum,recent_count,out))
    case _ <> tail: select(tail,complete,prior_hours,recent,eligible,out)

def ordered(m: String, c: String, x: String, n: String, k: String, y: String, +left: Nat, +right: Nat) -> Bool:
  Bool.pick(Bool,Nat.is_eq(left,right),String.is_lt(W.key(m,W.key(c,x)),W.key(n,W.key(k,y))),Nat.is_gt(left,right))

def by_increase(a: Anomaly, b: Anomaly) -> Bool:
  match a b:
    case Anomaly{m,c,x,_,_,_,_,_,_,increase,_,_} Anomaly{n,k,y,_,_,_,_,_,_,other,_,_}:
      ordered(m,c,x,n,k,y,increase,other)

def by_percentage(a: Anomaly, b: Anomaly) -> Bool:
  match a b:
    case Anomaly{m,c,x,_,_,_,_,bps,_,_,_,_} Anomaly{n,k,y,_,_,_,_,other,_,_,_,_}:
      ordered(m,c,x,n,k,y,bps,other)

def sorted(by_total: Bool, anomalies: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match by_total:
    case True{}: List.sort(~Anomaly,~by_increase,anomalies)
    case False{}: List.sort(~Anomaly,~by_percentage,anomalies)

def status(complete: Bool, recent: Nat, eligible: Nat, outliers: Nat) -> String:
  match complete recent eligible outliers:
    case False{} _ _ _: "incomplete_collection"
    case _ 0n _ _: "zero_activity"
    case _ _ 0n _: "insufficient_history"
    case _ _ _ 0n: "no_outliers"
    case _ _ _ _: "outliers"

def evaluated(+complete: Bool, by_total: Bool, selection: Selection) -> Evaluation:
  match selection:
    case Selection{+recent,+eligible,+anomalies}:
      Evaluation{Coverage{status(complete,recent,eligible,List.length(&2,Anomaly,anomalies)),recent,eligible},
        List.take(&2,Anomaly,sorted(by_total,anomalies),20n)}

def evaluate_window(+prior_hours: Nat, partial: Bool, observations: List<&2,Observation>,
    from: Nat, +cutoff: Nat) -> Evaluation:
  +complete = Bool.not(partial)
  table = group(observations,from,Nat.sub(cutoff,3600000n),cutoff,Map.new(&2,Bucket))
  evaluated(complete,Nat.is_gt(prior_hours,0n),select(Map.values(&2,Bucket,table),complete,prior_hours,0n,0n,[]))

def evaluate(partial: Bool, observations: List<&2,Observation>, from: Nat, cutoff: Nat) -> Evaluation:
  evaluate_window(0n,partial,observations,from,cutoff)

def evaluate_time(partial: Bool, observations: List<&2,Observation>, +from: Nat, +cutoff: Nat) -> Evaluation:
  prior_hours = Nat.max(1n,Nat.sub(Nat.div(Nat.sub(cutoff,from),3600000n),1n))
  evaluate_window(prior_hours,partial,observations,from,cutoff)
