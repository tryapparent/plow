import Base
import ../runtime/json.bend as W

type Day is Data:
  Day{dayMs: Nat, observedAttempts: Nat, reruns: Nat, missingEarlierAttempts: Nat,
    noJob: Nat, skippedJobs: Nat, failedJobs: Nat, missingStepClock: Nat, sampleCount: Nat,
    medianMs: Maybe<&2,Nat>}

type Observations is Data:
  Observations{attempts: Nat, reruns: Nat, noJob: Nat, skipped: Nat, failed: Nat, missing: Nat,
    samples: List<&2,Nat>, runs: Map<&2,AttemptCount>}

type AttemptCount is Data:
  AttemptCount{highest: Nat, seen: Nat}

type Days is Data:
  Days{values: Map<&2,Observations>}

def day_start(at: Nat) -> Nat:
  Nat.mul(Nat.div(at,86400000n),86400000n)

def empty() -> Days:
  Days{Map.new(&2,Observations)}

def empty_day() -> Observations:
  Observations{0n,0n,0n,0n,0n,0n,[],Map.new(&2,AttemptCount)}

def count_if(test: Bool) -> Nat:
  Bool.pick(Nat,test,1n,0n)

def count_run(found: Map<&2,AttemptCount> & AttemptCount, key: String, nth: Nat) -> Map<&2,AttemptCount>:
  match found:
    case (runs,AttemptCount{highest,seen}):
      Map.set(&2,AttemptCount,runs,key,AttemptCount{Nat.max(highest,nth),Nat.add(seen,1n)})

def with_sample(value: Maybe<&2,Nat>, values: List<&2,Nat>) -> List<&2,Nat>:
  match value:
    case Some{ms}: ms <> values
    case None{}: values

def timed(value: Maybe<&2,Nat>) -> Bool:
  match value:
    case Some{_}: True{}
    case None{}: False{}

def add_attempt(old: Observations, +run: String, +nth: Nat, job: String, +conclusion: String, step: String,
    duration: Maybe<&2,Nat>, sample: Maybe<&2,Nat>) -> Observations:
  match old:
    case Observations{attempts,reruns,absent,skipped,failed,missing,samples,runs}:
      +present = String.eq(job,"identified")
      +skipped_job = String.eq(conclusion,"skipped")
      +success = String.eq(conclusion,"success")
      +gap = Bool.and(success,Bool.or(Bool.not(String.eq(step,"identified")),Bool.not(timed(duration))))
      Observations{Nat.add(attempts,1n),Nat.add(reruns,count_if(Nat.is_gt(nth,1n))),
        Nat.add(absent,count_if(Bool.not(present))),Nat.add(skipped,count_if(skipped_job)),
        Nat.add(failed,count_if(Bool.and(present,Bool.not(Bool.or(skipped_job,success))))),
        Nat.add(missing,count_if(gap)),with_sample(sample,samples),
        count_run(Map.get(AttemptCount,AttemptCount{0n,0n},runs,run),run,nth)}

def add_day(found: Map<&2,Observations> & Observations, key: String, run: String, nth: Nat,
    job: String, outcome: String, step: String, clock: Maybe<&2,Nat>, sample: Maybe<&2,Nat>) -> Days:
  match found:
    case (table,old): Days{Map.set(&2,Observations,table,key,add_attempt(old,run,nth,job,outcome,step,clock,sample))}

def add(days: Days, at: Nat, run: String, nth: Nat, job: String, outcome: String, step: String,
    clock: Maybe<&2,Nat>, sample: Maybe<&2,Nat>) -> Days:
  match days:
    case Days{table}:
      +key = Nat.show(day_start(at))
      add_day(Map.get(Observations,empty_day(),table,key),key,run,nth,job,outcome,step,clock,sample)

def missing(runs: List<&2,AttemptCount>) -> Nat:
  match runs:
    case []: 0n
    case AttemptCount{highest,seen} <> rest: Nat.add(Nat.sub(highest,seen),missing(rest))

def at_rank(values: List<&2,Nat>, rank: Nat) -> Nat:
  match values rank:
    case [] _: 0n
    case a <> _ 0n: a
    case _ <> rest 1n+n: at_rank(rest,n)

def median(+count: Nat, values: List<&2,Nat>) -> Maybe<&2,Nat>:
  match count:
    case 0n: None{}
    case 1n+_:
      +sorted = List.sort(~Nat,~Nat.is_lt,values)
      +lower = at_rank(sorted,Nat.div(Nat.sub(count,1n),2n))
      +upper = at_rank(sorted,Nat.div(count,2n))
      Some{Nat.div(Nat.add(lower,upper),2n)}

def summarize(old: Observations, day: Nat) -> Day:
  match old:
    case Observations{attempts,reruns,absent,skipped,failed,gaps,+samples,runs}:
      +n = List.length(&2,Nat,samples)
      Day{day,attempts,reruns,missing(Map.values(&2,AttemptCount,runs)),absent,skipped,failed,gaps,n,median(n,samples)}

def day_rows(n: Nat, days: Map<&2,Observations> & Observations, +at: Nat) -> List<&2,Day>:
  match n days:
    case 0n _: []
    case 1n+tail Tuple{table,old}:
      +next = Nat.add(at,86400000n)
      summarize(old,at) <> day_rows(tail,Map.get(Observations,empty_day(),table,Nat.show(next)),next)

def series(days: Days, +start: Nat, n: Nat) -> List<&2,Day>:
  match days:
    case Days{table}: day_rows(n,Map.get(Observations,empty_day(),table,Nat.show(start)),start)
