import Base
import ./main.bend as C

type Total is Data:
  Total{durationMs: Nat, modelMs: Nat}

type Category is Data:
  Category{classification: String, durationMs: Nat}

type Point is Data:
  Point{timestampMs: Nat, cumulative: Total}

type Summary is Data:
  Summary{total: Total, categories: List<&2,Category>, points: List<&2,Point>}

type Buckets is Data:
  Buckets{total: Total, categories: Map<&2,Category>, days: Map<&2,Total>}

def zero() -> Total:
  Total{0n,0n}

def add(a: Total, b: Total) -> Total:
  match a b:
    case Total{elapsed,model} Total{x,y}: Total{Nat.add(elapsed,x),Nat.add(model,y)}

def day_start(at: Nat) -> Nat:
  Nat.mul(Nat.div(at,86400000n),86400000n)

def add_day(found: Map<&2,Total> & Total, key: String, delta: Total) -> Map<&2,Total>:
  match found:
    case (map,prior): Map.set(&2,Total,map,key,add(prior,delta))

def distribute(count: Nat, valid: Bool, +lo: Nat, +hi: Nat, +is_model: Bool, daily: Map<&2,Total>) -> Map<&2,Total>:
  match count valid:
    case 0n _: daily
    case 1n+n False{}: daily
    case 1n+n True{}:
      +start = day_start(lo)
      +end = Nat.min(Nat.add(start,86400000n),hi)
      +use = Nat.sub(end,lo)
      +key = Nat.show(start)
      distribute(n,Nat.is_lt(end,hi),end,hi,is_model,
        add_day(Map.get(Total,zero(),daily,key),key,Total{use,Bool.pick(Nat,is_model,use,0n)}))

def add_category(found: Map<&2,Category> & Category, +label: String, duration: Nat) -> Map<&2,Category>:
  match found:
    case (map,Category{_,prior}): Map.set(&2,Category,map,label,Category{label,Nat.add(prior,duration)})

def covered(eligible: Bool, +label: String, +lo: Nat, +hi: Nat, buckets: Buckets) -> Buckets:
  match eligible buckets:
    case False{} buckets: buckets
    case True{} Buckets{total,categories,daily}:
      +model = String.eq(label,"model_call")
      +elapsed = Nat.sub(hi,lo)
      Buckets{add(total,Total{elapsed,Bool.pick(Nat,model,elapsed,0n)}),
        add_category(Map.get(Category,Category{label,0n},categories,label),label,elapsed),
        distribute(Nat.add(Nat.div(Nat.sub(hi,day_start(lo)),86400000n),1n),True{},lo,hi,model,daily)}

def group(rows: List<&2,C.Interval>, +from: Nat, +cutoff: Nat, buckets: Buckets) -> Buckets:
  match rows:
    case []: buckets
    case C.Interval{+label,start,end} <> rest:
      +lo = Nat.max(start,from)
      +hi = Nat.min(end,cutoff)
      +eligible = Bool.and(Nat.is_lt(lo,hi),Bool.not(Bool.or(String.eq(label,"human_wait"),String.eq(label,"scheduled_wait"))))
      group(rest,from,cutoff,covered(eligible,label,lo,hi,buckets))

def category_before(first: Category, second: Category) -> Bool:
  match first second:
    case Category{a,_} Category{b,_}: String.is_lt(a,b)

def points(count: Nat, found: Map<&2,Total> & Total, +at: Nat, +cutoff: Nat, +prior: Total) -> List<&2,Point>:
  match count found:
    case 0n _: []
    case 1n+n Tuple{map,today}:
      +next = Nat.add(at,86400000n)
      +total = add(prior,today)
      Point{Nat.min(cutoff,next),total} <> points(n,Map.get(Total,zero(),map,Nat.show(next)),next,cutoff,total)

def summarize(buckets: Buckets, from: Nat, +cutoff: Nat) -> Summary:
  match buckets:
    case Buckets{total,categories,daily}:
      +first = day_start(from)
      count = Nat.div(Nat.add(Nat.sub(cutoff,first),86399999n),86400000n)
      Summary{total,List.sort(~Category,~category_before,Map.values(&2,Category,categories)),
        points(count,Map.get(Total,zero(),daily,Nat.show(first)),first,cutoff,zero())}

def summary(rows: List<&2,C.Interval>, +from: Nat, +cutoff: Nat) -> Summary:
  summarize(group(rows,from,cutoff,Buckets{zero(),Map.new(&2,Category),Map.new(&2,Total)}),from,cutoff)
