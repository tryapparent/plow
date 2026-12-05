import Base
import ../../runtime/json.bend as W
import ./cohorts.bend as C
import ../delivery-spend.bend as S

type Sample is Data:
  Sample{before: Maybe<&2,Nat>, after: Maybe<&2,Nat>, beforeSpend: Maybe<&2,Nat>, afterSpend: Maybe<&2,Nat>}

type Measure is Data:
  Measure{count: Nat, sum: Nat}

type Cohort is Data:
  Cohort{count: Nat, before: Measure, after: Measure, beforeSpend: Measure, afterSpend: Measure,
    totalTime: Measure, totalSpend: Measure}

type Scores is Data:
  Scores{before: Maybe<&2,Nat>, after: Maybe<&2,Nat>, beforeSpend: Maybe<&2,Nat>, afterSpend: Maybe<&2,Nat>}

type PhasePoint is Data:
  PhasePoint{merged: Nat, cohort: Cohort}

type Report is Data:
  Report{repository: String, preceding: String, recent: Cohort, prior: Cohort, scores: Scores, plant: Maybe<&2,Nat>, quality: Nat,
    phaseTrend: List<&2,PhasePoint>}

def key(repo: String, pr: String) -> String:
  W.key("plant",W.key(repo,pr))

def combine(before: Maybe<&2,Nat>, after: Maybe<&2,Nat>, found: Map<&2,S.Cost> & S.Cost) -> Sample:
  match found:
    case (_,S.Cost{_,_,_,_,a,b}): Sample{before,after,a,b}

def measures(row: C.Cycle, costs: Map<&2,S.Cost>) -> Sample:
  match row:
    case C.Cycle{repo,pr,_,_,_,_,_,_,_,_,C.Phases{before,after},prior,_}:
      combine(before,after,Map.get(S.Cost,prior,costs,key(repo,pr)))

def observe(value: Maybe<&2,Nat>, total: Measure) -> Measure:
  match value total:
    case Some{n} Measure{count,sum}: Measure{Nat.add(count,1n),Nat.add(sum,n)}
    case None{} total: total

def phase_total(before: Maybe<&2,Nat>, after: Maybe<&2,Nat>) -> Maybe<&2,Nat>:
  match before after:
    case Some{a} Some{b}: Some{Nat.add(a,b)}
    case _ _: None{}

def append(row: Sample, total: Cohort) -> Cohort:
  match row total:
    case Sample{+a,+b,+c,+d} Cohort{count,w,x,y,z,time,spend}:
      Cohort{Nat.add(count,1n),observe(a,w),observe(b,x),observe(c,y),observe(d,z),
        observe(phase_total(a,b),time),observe(phase_total(c,d),spend)}

def empty() -> Cohort:
  +zero : Measure = Measure{0n,0n}
  Cohort{0n,zero,zero,zero,zero,zero,zero}

def gather(rows: List<&2,C.Cycle>, +costs: Map<&2,S.Cost>, out: Cohort) -> Cohort:
  match rows:
    case []: out
    case row <> tail: gather(tail,costs,append(measures(row,costs),out))

def paired(before: Maybe<&2,Nat>, after: Maybe<&2,Nat>) -> Maybe<&2,Nat> & Maybe<&2,Nat>:
  match before after:
    case Some{a} Some{b}: (Some{a},Some{b})
    case _ _: (None{},None{})

def paired_sample(row: Sample) -> Sample:
  match row:
    case Sample{a,b,c,d}:
      (before,after) = paired(a,b)
      (before_spend,after_spend) = paired(c,d)
      Sample{before,after,before_spend,after_spend}

def phase_cohort(rows: List<&2,C.Cycle>, +costs: Map<&2,S.Cost>, out: Cohort) -> Cohort:
  match rows:
    case []: out
    case row <> tail: phase_cohort(tail,costs,append(paired_sample(measures(row,costs)),out))

# The oldest overlapping window is the ten PRs immediately before the newest ten.
def phase_trend(rows: List<&2,C.Cycle>, +costs: Map<&2,S.Cost>, left: Nat) -> List<&2,PhasePoint>:
  match left rows:
    case 1n+n (head <> +tail):
      match head:
        case C.Cycle{_,_,_,merged,_,_,_,_,_,_,_,_,_}:
          +window = List.take(&2,C.Cycle,head <> tail,10n)
          Bool.pick(List<&2,PhasePoint>,Nat.is_eq(List.length(&2,C.Cycle,window),10n),
            PhasePoint{merged,phase_cohort(window,costs,empty())} <> phase_trend(tail,costs,n),[])
    case _ _: []

# Compare against the half-up boundary for each candidate basis point.
# Divide the total before scaling so the native Nat stays in range.
def threshold(+total: Nat, +factor: Nat) -> Nat:
  Nat.add(Nat.mul(Nat.div(total,20000n),factor),
    Nat.div(Nat.add(Nat.mul(Nat.mod(total,20000n),factor),19999n),20000n))

def search_score(steps: Nat, +base: Nat, +total: Nat, +low: Nat, +high: Nat) -> Nat:
  match steps:
    case 0n: low
    case 1n+n:
      +mid = Nat.div(Nat.add(Nat.add(low,high),1n),2n)
      +above = Nat.is_ge(base,threshold(total,Nat.sub(Nat.mul(mid,2n),1n)))
      search_score(n,base,total,Bool.pick(Nat,above,mid,low),
        Bool.pick(Nat,above,high,Nat.max(low,Nat.sub(mid,1n))))

def score(recent: Measure, prior: Measure) -> Maybe<&2,Nat>:
  match recent prior:
    case Measure{0n,_} _: None{}
    case _ Measure{0n,_}: None{}
    case Measure{_,0n} Measure{_,0n}: Some{5000n}
    case Measure{rn,rs} Measure{pn,ps}:
      +base = Nat.mul(ps,rn)
      Some{search_score(14n,base,Nat.add(base,Nat.mul(rs,pn)),0n,10000n)}

def average(time: Maybe<&2,Nat>, spend: Maybe<&2,Nat>) -> Maybe<&2,Nat>:
  match time spend:
    case Some{a} Some{b}: Some{Nat.div(Nat.add(Nat.add(a,b),1n),2n)}
    case _ _: None{}

def total_score(recent: Cohort, prior: Cohort) -> Maybe<&2,Nat>:
  match recent prior:
    case Cohort{_,_,_,_,_,time,spend} Cohort{_,_,_,_,_,prior_time,prior_spend}:
      average(score(time,prior_time),score(spend,prior_spend))

def components(recent: Cohort, prior: Cohort) -> Scores:
  match recent prior:
    case Cohort{_,a,b,c,d,_,_} Cohort{_,w,x,y,z,_,_}: Scores{score(a,w),score(b,x),score(c,y),score(d,z)}

def observed(cohort: Cohort) -> Nat:
  match cohort:
    case Cohort{_,Measure{a,_},Measure{b,_},Measure{c,_},Measure{d,_},_,_}: Nat.add(Nat.add(a,b),Nat.add(c,d))

def compare(repository: String, preceding: String, +target: Nat, +recent: Cohort, +prior: Cohort, trend: List<&2,PhasePoint>) -> Report:
  +count = Nat.add(observed(recent),observed(prior))
  +slots = Nat.mul(4n,Nat.add(10n,target))
  Report{repository,preceding,recent,prior,components(recent,prior),total_score(recent,prior),
    Nat.div(Nat.add(Nat.mul(count,10000n),Nat.div(slots,2n)),slots),trend}

def limited(repository: String, +size: Nat, recent: Cohort, prior: List<&2,C.Cycle>, costs: Map<&2,S.Cost>) -> Report:
  compare(repository,Nat.show(size),size,recent,gather(List.take(&2,C.Cycle,prior,size),costs,empty()),[])

def repository(+repository: String, +costs: Map<&2,S.Cost>, rows: List<&2,C.Cycle>) -> List<&2,Report>:
  +sorted = List.sort(~C.Cycle,~C.newer,rows)
  +latest = List.take(&2,C.Cycle,sorted,20n)
  +recent = gather(List.take(&2,C.Cycle,latest,10n),costs,empty())
  +prior = List.drop(&2,C.Cycle,sorted,10n)
  +windows = Bool.pick(Nat,Nat.is_eq(List.length(&2,C.Cycle,latest),20n),11n,1n)
  [compare(repository,"50",50n,recent,gather(List.take(&2,C.Cycle,prior,50n),costs,empty()),phase_trend(latest,costs,windows)),
   limited(repository,100n,recent,prior,costs),
   limited(repository,500n,recent,prior,costs),
   compare(repository,"all",List.length(&2,C.Cycle,prior),recent,gather(prior,costs,empty()),[])]

type Group is Data:
  Group{key: String, rows: List<&2,C.Cycle>}

def insert(found: Map<&2,Group> & Group, +key: String, row: C.Cycle) -> Map<&2,Group>:
  match found:
    case (table,Group{_,prior}): Map.set(&2,Group,table,key,Group{key,row <> prior})

def group(rows: List<&2,C.Cycle>, +threads: Bool, table: Map<&2,Group>) -> Map<&2,Group>:
  match rows:
    case []: table
    case +row <> tail:
      match row threads:
        case C.Cycle{_,_,_,_,Some{+thread},_,_,_,_,_,_,_,_} True{}:
          group(tail,threads,insert(Map.get(Group,Group{thread,[]},table,thread),thread,row))
        case C.Cycle{+repo,_,_,_,_,_,_,_,_,_,_,_,_} False{}:
          group(tail,threads,insert(Map.get(Group,Group{repo,[]},table,repo),repo,row))
        case _ _: group(tail,threads,table)

def reports(rows: List<&2,Group>, +costs: Map<&2,S.Cost>) -> List<&2,Report>:
  match rows:
    case []: []
    case Group{repo,samples} <> tail: List.append(&2,Report,repository(repo,costs,samples),reports(tail,costs))

def report(rows: List<&2,C.Cycle>, costs: Map<&2,S.Cost>) -> List<&2,Report>:
  reports(Map.values(&2,Group,group(rows,False{},Map.new(&2,Group))),costs)

def previous(rows: List<&2,C.Cycle>) -> Nat:
  match rows:
    case []: 0n
    case C.Cycle{_,_,_,merged,_,_,_,_,_,_,_,_,_} <> _: merged

def window(row: C.Cycle, +prior: Nat, next_open: Maybe<&2,Nat>, +tail: List<&2,S.Target>) -> List<&2,S.Target>:
  match row next_open:
    case C.Cycle{repo,pr,Some{+opened},+merged,Some{thread},Some{start},_,_,_,_,_,_,_} Some{next}:
      +lo = Nat.max(start,prior)
      +valid = Bool.and(Nat.is_le(lo,opened),Bool.and(Nat.is_lt(lo,merged),Nat.is_le(merged,next)))
      Bool.pick(List<&2,S.Target>,valid,S.Target{key(repo,pr),thread,lo,merged,Some{opened},False{}} <> tail,tail)
    case _ _: tail

def opening(row: C.Cycle) -> Maybe<&2,Nat>:
  match row:
    case C.Cycle{_,_,opened,_,_,_,_,_,_,_,_,_,_}: opened

def windows(rows: List<&2,C.Cycle>, next_open: Maybe<&2,Nat>, out: List<&2,S.Target>) -> List<&2,S.Target>:
  match rows:
    case []: out
    case +row <> +tail: windows(tail,opening(row),window(row,previous(tail),next_open,out))

def history(groups: List<&2,Group>, out: List<&2,S.Target>) -> List<&2,S.Target>:
  match groups:
    case []: out
    case Group{_,rows} <> tail:
      +ordered = List.sort(~C.Cycle,~C.newer,rows)
      history(tail,windows(ordered,Some{previous(ordered)},out))

def targets(rows: List<&2,C.Cycle>) -> List<&2,S.Target>:
  history(Map.values(&2,Group,group(rows,True{},Map.new(&2,Group))),[])

type SpendEstimate is Data:
  NoEstimate{}
  SpendEstimate{amount: Nat, coverage: String}

def record_estimate(found: Map<&2,S.Cost> & S.Cost, key: String, partial: Bool,
    estimates: Map<&2,SpendEstimate>) -> Map<&2,SpendEstimate>:
  match found:
    case (_,S.Cost{_,_,_,status,Some{before},Some{after}}):
      +complete = Bool.and(String.eq(status,"measured"),Bool.not(partial))
      +coverage = Bool.pick(String,complete,"sequential-estimate","partial-sequential-estimate")
      Map.set(&2,SpendEstimate,estimates,key,SpendEstimate{Nat.add(before,after),coverage})
    case _: estimates

def collect_estimates(rows: List<&2,C.Cycle>, +costs: Map<&2,S.Cost>, +partial: Bool,
    estimates: Map<&2,SpendEstimate>) -> Map<&2,SpendEstimate>:
  match rows:
    case []: estimates
    case C.Cycle{+repo,+pr,_,_,_,_,_,_,_,_,_,S.Cost{_,_,_,"ambiguous",_,_},_} <> tail:
      collect_estimates(tail,costs,partial,
        record_estimate(Map.get(S.Cost,S.unmeasured("missing-usage"),costs,key(repo,pr)),W.key(repo,pr),partial,estimates))
    case _ <> tail: collect_estimates(tail,costs,partial,estimates)

def group_estimates(groups: List<&2,Group>, +costs: Map<&2,S.Cost>, +partial: Bool,
    estimates: Map<&2,SpendEstimate>) -> Map<&2,SpendEstimate>:
  match groups:
    case []: estimates
    # A single retained merge and another link alone do not establish a sequence.
    case Group{_,a <> b <> rest} <> tail:
      group_estimates(tail,costs,partial,collect_estimates(a <> b <> rest,costs,partial,estimates))
    case _ <> tail: group_estimates(tail,costs,partial,estimates)

def spend_estimates(rows: List<&2,C.Cycle>, costs: Map<&2,S.Cost>, partial: Bool) -> Map<&2,SpendEstimate>:
  group_estimates(Map.values(&2,Group,group(rows,True{},Map.new(&2,Group))),costs,partial,Map.new(&2,SpendEstimate))
