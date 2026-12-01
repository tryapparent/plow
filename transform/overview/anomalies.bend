import Base
import ../runtime/event.bend as E
import ../runtime/json.bend as W

type Observation is Data:
  Observation{metric: String, category: String, activity: String, at: Nat, amount: Nat, reference: E.Reference}

type Bucket is Data:
  Bucket{sum: Nat, count: Nat, current: Maybe<&2,Observation>}

type Anomaly is Data:
  Anomaly{metric: String, category: String, activity: String, at: Nat, observed: Nat, baseline: Nat,
    sampleSize: Nat, deviationBasisPoints: Nat, reference: E.Reference}

def revision() -> String:
  "prior-mean-5-samples-50-percent-v1"

def before_reference(a: E.Reference, b: E.Reference) -> Bool:
  match a b:
    case E.Reference{_,_,_,_,x} E.Reference{_,_,_,_,y}: String.is_lt(x,y)

def prefer(+a: Observation, +b: Observation) -> Observation:
  match a b:
    case Observation{_,_,_,+at,+amount,ref} Observation{_,_,_,+bt,+value,other}:
      +later = Bool.or(Nat.is_gt(at,bt),Bool.and(Nat.is_eq(at,bt),before_reference(ref,other)))
      Bool.pick(Observation,Bool.or(Nat.is_gt(amount,value),Bool.and(Nat.is_eq(amount,value),later)),a,b)

def current(prior: Maybe<&2,Observation>, +event: Observation) -> Maybe<&2,Observation>:
  match prior:
    case None{}: Some{event}
    case Some{old}: Some{prefer(event,old)}

def update(found: Map<&2,Bucket> & Bucket, key: String, recent: Bool, value: Nat, event: Observation) -> Map<&2,Bucket>:
  match found recent:
    case (table,Bucket{sum,count,old}) True{}:
      Map.set(&2,Bucket,table,key,Bucket{sum,count,current(old,event)})
    case (table,Bucket{sum,count,old}) False{}:
      Map.set(&2,Bucket,table,key,Bucket{Nat.add(sum,value),Nat.add(count,1n),old})

def record(eligible: Bool, +event: Observation, recent: Bool, table: Map<&2,Bucket>) -> Map<&2,Bucket>:
  match eligible event:
    case True{} Observation{metric,category,activity,_,amount,_}:
      +key = W.key(metric,W.key(category,activity))
      update(Map.get(Bucket,Bucket{0n,0n,None{}},table,key),key,recent,amount,event)
    case _ _: table

def timed(+event: Observation, from: Nat, compare: Nat, cutoff: Nat, table: Map<&2,Bucket>) -> Map<&2,Bucket>:
  match event:
    case Observation{_,_,activity,+at,_,_}:
      +inside = Bool.and(Nat.is_ge(at,from),Nat.is_lt(at,cutoff))
      record(Bool.and(inside,W.named(activity)),event,Nat.is_ge(at,compare),table)

def group(events: List<&2,Observation>, +from: Nat, +compare: Nat, +cutoff: Nat, table: Map<&2,Bucket>) -> Map<&2,Bucket>:
  match events:
    case []: table
    case event <> rest: group(rest,from,compare,cutoff,timed(event,from,compare,cutoff,table))

def qualify(eligible: Bool, event: Observation, +baseline_sum: Nat, +n: Nat, prior: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match eligible event:
    case True{} Observation{metric,category,activity,at,+amount,reference}:
      +excess = Nat.sub(Nat.mul(amount,n),baseline_sum)
      +bps = Nat.div(Nat.mul(excess,10000n),baseline_sum)
      Anomaly{metric,category,activity,at,amount,Nat.div(baseline_sum,n),n,bps,reference} <> prior
    case _ _: prior

def compare_observation(+event: Observation, +sum: Nat, +count: Nat, prior: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match event:
    case Observation{_,_,_,_,value,_}:
      +sufficient = Bool.and(Nat.is_ge(count,5n),Nat.is_gt(sum,0n))
      +excess = Nat.sub(Nat.mul(value,count),sum)
      qualify(Bool.and(sufficient,Nat.is_ge(Nat.mul(excess,2n),sum)),event,sum,count,prior)

def anomaly(bucket: Bucket, prior: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match bucket:
    case Bucket{sum,count,Some{event}}: compare_observation(event,sum,count,prior)
    case _: prior

def select(buckets: List<&2,Bucket>, out: List<&2,Anomaly>) -> List<&2,Anomaly>:
  match buckets:
    case []: out
    case bucket <> tail: select(tail,anomaly(bucket,out))

def before(a: Anomaly, b: Anomaly) -> Bool:
  match a b:
    case Anomaly{m,c,x,_,_,_,_,+d,_} Anomaly{n,k,y,_,_,_,_,+e,_}:
      Bool.pick(Bool,Nat.is_eq(d,e),String.is_lt(W.key(m,W.key(c,x)),W.key(n,W.key(k,y))),Nat.is_gt(d,e))

def rank(partial: Bool, observations: List<&2,Observation>, from: Nat, +cutoff: Nat) -> List<&2,Anomaly>:
  match partial:
    case True{}: []
    case False{}:
      +table = group(observations,from,Nat.sub(cutoff,86400000n),cutoff,Map.new(&2,Bucket))
      List.take(&2,Anomaly,List.sort(~Anomaly,~before,select(Map.values(&2,Bucket,table),[])),20n)
