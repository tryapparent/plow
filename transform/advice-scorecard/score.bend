import Base
import ../ci-verifier/trend.bend as Trend

type TrialWindow is Data:
  TrialWindow{from: Nat, until: Nat}

type Trial is Data:
  Trial{id: String, mode: String, intervention: String, registered: Nat,
    baseline: TrialWindow, outcome: TrialWindow, minimum: Nat, ratio: Nat}

type Receipt is Data:
  Receipt{created: Nat, run: String, attempt: Nat, head: String, job: String, step: Nat,
    digest: String, clock: String, hour: String, measured: Maybe<&2,Nat>}

type Snapshot is Data:
  Snapshot{cutoff: Nat, start: Nat, incomplete: Bool, rows: List<&2,Receipt>}

type Sample is Data:
  Sample{receipt: Receipt, disposition: String}

type Cohort is Data:
  Cohort{coverage: String, cutoff: Nat, count: Nat, median: Maybe<&2,Nat>, samples: List<&2,Sample>}

type Selection is Data:
  Selection{rows: List<&2,Sample>, times: List<&2,Nat>, duplicate: Bool}

type Score is Data:
  Score{status: String, baseline: Cohort, outcome: Cohort}

def all(checks: List<&2,Bool>) -> Bool:
  match checks:
    case []: True{}
    case True{} <> rest: all(rest)
    case False{} <> _: False{}

def clock(row: Receipt) -> Nat:
  match row:
    case Receipt{at,_,_,_,_,_,_,_,_,_}: at

def valid_window(window: TrialWindow) -> Bool:
  match window:
    case TrialWindow{+a,b}: Bool.and(Nat.is_gt(a,0n),Nat.is_lt(a,b))

def valid_registration(mode: String, +registered: Nat, baseline_end: Nat, outcome_start: Nat) -> Bool:
  match mode:
    case "historical": Nat.is_eq(registered,0n)
    case "prospective": Bool.and(Nat.is_le(baseline_end,registered),Nat.is_lt(registered,outcome_start))
    case _: False{}

def valid_design(trial: Trial) -> Bool:
  match trial:
    case Trial{id,mode,_,registered,+base,+out,+minimum,ratio}:
      match base out:
        case TrialWindow{_,+before} TrialWindow{+after,_}:
          all([Bool.not(String.is_empty(id)),valid_window(base),valid_window(out),Nat.is_le(before,after),
            valid_registration(mode,registered,before,after),
            Nat.is_gt(minimum,0n),Nat.is_le(minimum,80n),Nat.is_gt(ratio,0n)])

def valid(+trial: Trial) -> Bool:
  match trial:
    case Trial{_,_,intervention,_,_,_,_,_}:
      Bool.and(Nat.is_eq(String.length(intervention),40n),valid_design(trial))

def key(row: Receipt) -> String:
  match row:
    case Receipt{_,run,attempt,_,_,_,_,_,_,_}: String.concat([run,":",Nat.show(attempt)])

def prior(a: Receipt, b: Receipt) -> Bool:
  match a b:
    case Receipt{+x,run,attempt,_,_,_,_,_,_,_} Receipt{+y,other,nth,_,_,_,_,_,_,_}:
      +first = String.concat([run,":",Nat.show(attempt)])
      +second = String.concat([other,":",Nat.show(nth)])
      Bool.pick(Bool,Nat.is_eq(x,y),String.is_lt(first,second),Nat.is_lt(x,y))

def exact(row: Receipt) -> Bool:
  match row:
    case Receipt{_,run,_,head,job,step,digest,clock,hour,_}:
      all([Bool.not(String.is_empty(run)),Nat.is_eq(String.length(head),40n),
        Bool.not(String.is_empty(job)),Nat.is_gt(step,0n),Nat.is_eq(String.length(digest),64n),
        Bool.not(String.is_empty(clock)),Bool.not(String.is_empty(hour))])

def sample(+row: Receipt) -> Sample:
  match row:
    case Receipt{_,_,1n,_,_,_,_,_,_,Some{_}}:
      Sample{row,Bool.pick(String,exact(row),"measured","missing_locator")}
    case Receipt{_,_,1n,_,_,_,_,_,_,None{}}: Sample{row,"no_prepared_measurement"}
    case _: Sample{row,"other_attempt"}

def timings(item: Sample, times: List<&2,Nat>) -> List<&2,Nat>:
  match item:
    case Sample{Receipt{_,_,_,_,_,_,_,_,_,Some{ms}},"measured"}: ms <> times
    case _: times

def include(+head: Sample, tail: Selection, duplicate: Bool) -> Selection:
  match tail:
    case Selection{rows,times,conflict}:
      Selection{head <> rows,timings(head,times),Bool.or(duplicate,conflict)}

def was_seen(found: Map<&2,Bool> & Bool) -> Bool:
  match found:
    case (_,present): present

def select(rows: List<&2,Receipt>, +seen: Map<&2,Bool>) -> Selection:
  match rows:
    case []: Selection{[],[],False{}}
    case +row <> rest:
      +id = key(row)
      include(sample(row),select(rest,Map.set(&2,Bool,seen,id,True{})),was_seen(Map.has(&2,Bool,seen,id)))

def in_window(+from: Nat, +until: Nat, rows: List<&2,Receipt>) -> List<&2,Receipt>:
  match rows:
    case []: []
    case +row <> rest:
      +at = clock(row)
      +tail = in_window(from,until,rest)
      Bool.pick(List<&2,Receipt>,Bool.and(Nat.is_le(from,at),Nat.is_lt(at,until)),row <> tail,tail)

def missing_locator(items: List<&2,Sample>) -> Bool:
  match items:
    case []: False{}
    case Sample{_,"missing_locator"} <> _: True{}
    case _ <> rest: missing_locator(rest)

def cap_overlaps(+from: Nat, +rows: List<&2,Receipt>) -> Bool:
  match rows:
    case []: False{}
    case row <> _:
      Bool.and(Nat.is_ge(List.length(&2,Receipt,rows),80n),Nat.is_le(from,clock(row)))

def coverage(unavailable: Bool, open: Bool, partial: Bool, ambiguous: Bool) -> String:
  match unavailable open partial ambiguous:
    case True{} _ _ _: "unavailable"
    case _ _ True{} _: "partial_publication"
    case _ _ _ True{}: "ambiguous_evidence"
    case _ True{} _ _: "window_open"
    case _ _ _ _: "retained"

def summarize(+cutoff: Nat, until: Nat, partial: Bool, selected: Selection) -> Cohort:
  match selected:
    case Selection{+items,+times,duplicate}:
      +count = List.length(&2,Nat,times)
      Cohort{coverage(Nat.is_eq(cutoff,0n),Nat.is_lt(cutoff,until),partial,Bool.or(duplicate,missing_locator(items))),
        cutoff,count,Trend.median(count,times),items}

def cohort(window: TrialWindow, snapshot: Snapshot) -> Cohort:
  match window snapshot:
    case TrialWindow{+from,+until} Snapshot{cutoff,start,incomplete,input}:
      +rows = List.sort(~Receipt,~prior,input)
      summarize(cutoff,until,Bool.or(incomplete,Bool.or(Nat.is_gt(start,from),cap_overlaps(from,rows))),
        select(in_window(from,until,rows),Map.new(&2,Bool)))

def compare(baseline: Maybe<&2,Nat>, outcome: Maybe<&2,Nat>, ratio: Nat) -> String:
  match baseline outcome:
    case Some{1n+b} Some{o}:
      Bool.pick(String,Nat.is_le(Nat.mul(o,10000n),Nat.mul(1n+b,ratio)),"met","missed")
    case _ _: "insufficient_measurements"

def baseline_late(base: Cohort, mode: String, registered: Nat) -> Bool:
  match base:
    case Cohort{_,cutoff,_,_,_}:
      Bool.and(String.eq(mode,"prospective"),Nat.is_gt(cutoff,registered))

def verdict(late: Bool, base: Cohort, out: Cohort, +minimum: Nat, ratio: Nat) -> String:
  match late base out:
    case True{} _ _: "baseline_after_registration"
    case _ Cohort{"retained",_,n,b,_} Cohort{"retained",_,m,o,_}:
      Bool.pick(String,Bool.and(Nat.is_ge(n,minimum),Nat.is_ge(m,minimum)),
        compare(b,o,ratio),"insufficient_measurements")
    case _ Cohort{"retained",_,_,_,_} Cohort{"window_open",_,_,_,_}: "pending"
    case _ Cohort{"retained",_,_,_,_} Cohort{"unavailable",_,_,_,_}: "pending"
    case _ _ _: "evidence_gap"

def evaluate(trial: Trial, baseline: Snapshot, outcome: Snapshot) -> Score:
  match trial:
    case Trial{_,mode,_,registered,b,o,minimum,ratio}:
      +base = cohort(b,baseline)
      +out = cohort(o,outcome)
      Score{verdict(baseline_late(base,mode,registered),base,out,minimum,ratio),base,out}
