import Base
import ./report.bend as S
import ./reconcile.bend as R
import ./pricing.bend as P
import ./attribution.bend as A
import ../overview/anomalies.bend as Anomaly
import ../runtime/json.bend as W
import ./votes.bend as V

type Totals is Data:
  Totals{estimatedUsdNano: Nat, implementationUsdNano: Nat, priced: Nat, unpriced: Nat, unattributed: Nat,
    usageRequests: Nat, reportedTokens: Nat}

type Category is Data:
  Category{name: String, totals: Totals}

type Point is Data:
  Point{startMs: Nat, pointMs: Nat, totals: Totals, cumulative: Totals}

type Summary is Data:
  Summary{totals: Totals, categories: List<&2,Category>, providers: List<&2,Category>, days: List<&2,Point>, hours: List<&2,Point>}

type Buckets is Data:
  Buckets{total: Totals, categories: Map<&2,Category>, providers: Map<&2,Category>, days: Map<&2,Totals>, hours: Map<&2,Totals>}

def zero() -> Totals:
  Totals{0n,0n,0n,0n,0n,0n,0n}

def add(a: Totals, b: Totals) -> Totals:
  match a b:
    case Totals{cost,implementation,priced,unknown,unattributed,requests,tokens} Totals{c,i,p,u,v,r,t}:
      Totals{Nat.add(cost,c),Nat.add(implementation,i),Nat.add(priced,p),Nat.add(unknown,u),Nat.add(unattributed,v),
        Nat.add(requests,r),Nat.add(tokens,t)}

def amount(estimate: P.Estimate, +name: String, tokens: Nat) -> Totals:
  match estimate:
    case P.Estimated{+cost}:
      Totals{cost,Bool.pick(Nat,String.eq(name,"Implement"),cost,0n),1n,0n,
        Bool.pick(Nat,String.eq(name,"Unattributed"),1n,0n),1n,tokens}
    case P.Unpriced{_}: Totals{0n,0n,0n,1n,0n,1n,tokens}

def bucket_start(at: Nat, +width: Nat) -> Nat:
  Nat.mul(Nat.div(at,width),width)

def category(found: Map<&2,Category> & Category, +name: String, delta: Totals) -> Map<&2,Category>:
  match found:
    case (map,Category{_,prior}): Map.set(&2,Category,map,name,Category{name,add(prior,delta)})

def add_bucket(found: Map<&2,Totals> & Totals, key: String, delta: Totals) -> Map<&2,Totals>:
  match found:
    case (map,prior): Map.set(&2,Totals,map,key,add(prior,delta))

def add_provider(provider: Maybe<&2,String>, providers: Map<&2,Category>, delta: Totals) -> Map<&2,Category>:
  match provider:
    case Some{+name}: category(Map.get(Category,Category{name,zero()},providers,name),name,delta)
    case None{}: providers

def add_sample(buckets: Buckets, +at: Nat, +name: String, provider: Maybe<&2,String>, +delta: Totals) -> Buckets:
  match buckets:
    case Buckets{total,categories,providers,days,hours}:
      +day = Nat.show(bucket_start(at,86400000n))
      +hour = Nat.show(bucket_start(at,3600000n))
      Buckets{add(total,delta),category(Map.get(Category,Category{name,zero()},categories,name),name,delta),
        add_provider(provider,providers,delta),add_bucket(Map.get(Totals,zero(),days,day),day,delta),
        add_bucket(Map.get(Totals,zero(),hours,hour),hour,delta)}

def accumulate(buckets: Buckets, at: Nat, +label: String, outcome: R.Decision, usage: S.Usage) -> Buckets:
  match outcome usage:
    case R.Count{estimated,_} S.Usage{provider,tokens,_}:
      +name = W.prefer(label,"Unattributed")
      add_sample(buckets,at,name,Some{provider},amount(estimated,name,tokens))
    case R.Repeated{} _: buckets
    case R.Uncertain{_} _: add_sample(buckets,at,"Unattributed",None{},Totals{0n,0n,0n,1n,0n,0n,0n})

def update_vote(key: String, label: String, found: Map<&2,V.Votes> & V.Votes) -> Map<&2,V.Votes>:
  match found:
    case (windows,votes): Map.set(&2,V.Votes,windows,key,V.add(label,votes))

def window_votes(samples: List<&2,S.Sample>, windows: Map<&2,V.Votes>) -> Map<&2,V.Votes>:
  match samples:
    case []: windows
    case S.Sample{session,at,_,_,R.Count{_,_},_,_,_,_,purpose} <> rest:
      +key = V.key(session,at)
      window_votes(rest,update_vote(key,purpose,Map.get(V.Votes,V.empty(),windows,key)))
    case _ <> rest: window_votes(rest,windows)

def window_label(found: Map<&2,V.Votes> & V.Votes) -> Map<&2,V.Votes> & String:
  match found:
    case (windows,votes): (windows,V.winner(votes,True{}))

def group_window(found: Map<&2,V.Votes> & String, at: Nat, result: R.Decision, usage: S.Usage,
    buckets: Buckets) -> Map<&2,V.Votes> & Buckets:
  match found:
    case (windows,label): (windows,accumulate(buckets,at,label,result,usage))

def group(samples: List<&2,S.Sample>, state: Map<&2,V.Votes> & Buckets) -> Buckets:
  match samples state:
    case [] Tuple{_,buckets}: buckets
    case S.Sample{session,+at,_,_,result,_,_,usage,_,_} <> rest Tuple{windows,buckets}:
      group(rest,group_window(window_label(Map.get(V.Votes,V.empty(),windows,V.key(session,at))),at,result,usage,buckets))

def category_before(first: Category, second: Category) -> Bool:
  match first second:
    case Category{a,_} Category{b,_}: String.is_lt(a,b)

def ordered(table: Map<&2,Category>) -> List<&2,Category>:
  List.sort(~Category,~category_before,Map.values(&2,Category,table))

def points(count: Nat, found: Map<&2,Totals> & Totals, +at: Nat, +cutoff: Nat, +width: Nat, +prior: Totals) -> List<&2,Point>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{map,+bucket}:
      +next = Nat.add(at,width)
      +total = add(prior,bucket)
      Point{at,Nat.min(cutoff,next),bucket,total} <> points(n,Map.get(Totals,zero(),map,Nat.show(next)),next,cutoff,width,total)

def series(buckets: Map<&2,Totals>, from: Nat, +cutoff: Nat, +width: Nat) -> List<&2,Point>:
  +first = bucket_start(from,width)
  count = Nat.div(Nat.add(Nat.sub(cutoff,first),Nat.sub(width,1n)),width)
  points(count,Map.get(Totals,zero(),buckets,Nat.show(first)),first,cutoff,width,zero())

def summarize(buckets: Buckets, +from: Nat, +cutoff: Nat) -> Summary:
  match buckets:
    case Buckets{total,categories,providers,days,hours}:
      Summary{total,ordered(categories),ordered(providers),
        series(days,from,cutoff,86400000n),series(hours,from,cutoff,3600000n)}

def summary(+samples: List<&2,S.Sample>, from: Nat, cutoff: Nat) -> Summary:
  windows = window_votes(samples,Map.new(&2,V.Votes))
  buckets : Buckets = Buckets{zero(),Map.new(&2,Category),Map.new(&2,Category),Map.new(&2,Totals),Map.new(&2,Totals)}
  summarize(group(samples,(windows,buckets)),from,cutoff)

def observations(samples: List<&2,S.Sample>) -> List<&2,Anomaly.Observation>:
  match samples:
    case []: []
    case S.Sample{_,at,_,ref,R.Count{P.Estimated{amount},False{}},A.Observed{category,activity},Some{_},_,_,_} <> rest:
      Anomaly.Observation{"estimated_usd_nano",category,activity,at,amount,ref,None{}} <> observations(rest)
    case _ <> rest: observations(rest)
