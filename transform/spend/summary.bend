import Base
import ./report.bend as S
import ./reconcile.bend as R
import ./pricing.bend as P
import ./attribution.bend as A
import ../overview/anomalies.bend as Anomaly

type Totals is Data:
  Totals{estimatedUsdNano: Nat, implementationUsdNano: Nat, priced: Nat, unpriced: Nat, unattributed: Nat}

type Category is Data:
  Category{name: String, totals: Totals}

type Day is Data:
  Day{dayMs: Nat, pointMs: Nat, daily: Totals, cumulative: Totals}

type Summary is Data:
  Summary{totals: Totals, categories: List<&2,Category>, days: List<&2,Day>}

type Buckets is Data:
  Buckets{total: Totals, categories: Map<&2,Category>, days: Map<&2,Totals>}

def zero() -> Totals:
  Totals{0n,0n,0n,0n,0n}

def add(a: Totals, b: Totals) -> Totals:
  match a b:
    case Totals{cost,implementation,priced,unknown,unattributed} Totals{c,i,p,u,v}:
      Totals{Nat.add(cost,c),Nat.add(implementation,i),Nat.add(priced,p),Nat.add(unknown,u),Nat.add(unattributed,v)}

def activity_name(activity: A.Activity) -> String:
  match activity:
    case A.Observed{label,_}: label
    case _: "Unattributed"

def amount(estimate: P.Estimate, +name: String) -> Totals:
  match estimate:
    case P.Estimated{+cost}:
      Totals{cost,Bool.pick(Nat,String.eq(name,"Implement"),cost,0n),1n,0n,
        Bool.pick(Nat,String.eq(name,"Unattributed"),1n,0n)}
    case P.Unpriced{_}: Totals{0n,0n,0n,1n,0n}

def day_start(at: Nat) -> Nat:
  Nat.mul(Nat.div(at,86400000n),86400000n)

def category(found: Map<&2,Category> & Category, +name: String, delta: Totals) -> Map<&2,Category>:
  match found:
    case (map,Category{_,prior}): Map.set(&2,Category,map,name,Category{name,add(prior,delta)})

def day(found: Map<&2,Totals> & Totals, key: String, delta: Totals) -> Map<&2,Totals>:
  match found:
    case (map,prior): Map.set(&2,Totals,map,key,add(prior,delta))

def add_sample(buckets: Buckets, at: Nat, +name: String, +delta: Totals) -> Buckets:
  match buckets:
    case Buckets{total,categories,days}:
      +key = Nat.show(day_start(at))
      Buckets{add(total,delta),category(Map.get(Category,Category{name,zero()},categories,name),name,delta),
        day(Map.get(Totals,zero(),days,key),key,delta)}

def accumulate(buckets: Buckets, at: Nat, activity: A.Activity, outcome: R.Decision) -> Buckets:
  match outcome:
    case R.Count{estimated,_}:
      +name = activity_name(activity)
      add_sample(buckets,at,name,amount(estimated,name))
    case R.Repeated{}: buckets
    case R.Uncertain{_}: add_sample(buckets,at,"Unattributed",Totals{0n,0n,0n,1n,0n})

def group(samples: List<&2,S.Sample>, buckets: Buckets) -> Buckets:
  match samples:
    case []: buckets
    case S.Sample{_,at,_,_,result,activity,_} <> rest: group(rest,accumulate(buckets,at,activity,result))

def category_before(first: Category, second: Category) -> Bool:
  match first second:
    case Category{a,_} Category{b,_}: String.is_lt(a,b)

def days(count: Nat, found: Map<&2,Totals> & Totals, +at: Nat, +cutoff: Nat, +prior: Totals) -> List<&2,Day>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{map,+today}:
      +next = Nat.add(at,86400000n)
      +total = add(prior,today)
      Day{at,Nat.min(cutoff,next),today,total} <> days(n,Map.get(Totals,zero(),map,Nat.show(next)),next,cutoff,total)

def summarize(buckets: Buckets, +from: Nat, +cutoff: Nat) -> Summary:
  match buckets:
    case Buckets{total,categories,daily}:
      +first = day_start(from)
      count = Nat.div(Nat.add(Nat.sub(cutoff,first),86399999n),86400000n)
      Summary{total,List.sort(~Category,~category_before,Map.values(&2,Category,categories)),
        days(count,Map.get(Totals,zero(),daily,Nat.show(first)),first,cutoff,zero())}

def summary(samples: List<&2,S.Sample>, from: Nat, cutoff: Nat) -> Summary:
  summarize(group(samples,Buckets{zero(),Map.new(&2,Category),Map.new(&2,Totals)}),from,cutoff)

def observations(samples: List<&2,S.Sample>) -> List<&2,Anomaly.Observation>:
  match samples:
    case []: []
    case S.Sample{_,at,_,ref,R.Count{P.Estimated{amount},False{}},A.Observed{category,activity},Some{_}} <> rest:
      Anomaly.Observation{"estimated_usd_nano",category,activity,at,amount,ref} <> observations(rest)
    case _ <> rest: observations(rest)
