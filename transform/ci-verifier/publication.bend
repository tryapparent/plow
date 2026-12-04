import Base
import ../runtime/json.bend as W
import ./trend.bend as T
import ./inventory.bend as I
import ./cohorts.bend as C

type Receipt is Data:
  Receipt{runId: String, attempt: Nat, headSha: String, observedMs: Nat, runCreatedMs: Nat,
    attemptConclusion: String, attemptCreatedMs: Maybe<&2,Nat>, attemptStartedMs: Maybe<&2,Nat>, attemptUpdatedMs: Maybe<&2,Nat>,
    lastJobCompletedMs: Maybe<&2,Nat>, attemptQueueMs: Maybe<&2,Nat>,
    jobEvidence: String, jobId: String, jobConclusion: String, jobCreatedMs: Maybe<&2,Nat>,
    jobStartedMs: Maybe<&2,Nat>, jobCompletedMs: Maybe<&2,Nat>, jobQueueMs: Maybe<&2,Nat>,
    jobRuntimeMs: Maybe<&2,Nat>, stepEvidence: String, stepNumber: Maybe<&2,Nat>, stepConclusion: String,
    stepStartedMs: Maybe<&2,Nat>, stepCompletedMs: Maybe<&2,Nat>, stepRuntimeMs: Maybe<&2,Nat>,
    sampleMs: Maybe<&2,Nat>, runToLastJobMs: Maybe<&2,Nat>, jobs: Maybe<&2,List<&2,I.Job>>, jobSummary: Maybe<&2,I.Summary>, sourceHour: String, sourceClock: String, sourceDigest: String}

type Revision is Data:
  Missing{}
  Exact{observed: Nat, id: String, receipt: Receipt}
  Conflict{observed: Nat}

type Index is Data:
  Index{revisions: Map<&2,Revision>, rejected: Nat}

type Report is Data:
  Rejected{}
  Report{windowStartMs: Nat, cutoffMs: Nat, readPartial: Bool, rejected: Nat,
    conflicts: Nat, observedFromMs: Maybe<&2,Nat>, observedThroughMs: Maybe<&2,Nat>,
    days: List<&2,T.Day>, receipts: List<&2,Receipt>, runCohorts: List<&2,C.Cohort>}

def ordered_when_known(left: Maybe<&2,Nat>, right: Maybe<&2,Nat>) -> Bool:
  match left right:
    case Some{a} Some{b}: Nat.is_le(a,b)
    case _ _: True{}

def receipt(+record: W.Value, +ref: W.Value, +run: String, +attempt: Nat, +created: Nat, observed: Nat, +cutoff: Nat) -> Receipt:
  +ac = I.clock(record,"attemptCreatedMs",cutoff)
  +as = I.clock(record,"attemptStartedMs",cutoff)
  +jc = I.clock(record,"jobCreatedMs",cutoff)
  +js = I.clock(record,"jobStartedMs",cutoff)
  +je = I.clock(record,"jobCompletedMs",cutoff)
  +ss = I.clock(record,"stepStartedMs",cutoff)
  +se = I.clock(record,"stepCompletedMs",cutoff)
  +bounds_match = Bool.and(ordered_when_known(js,ss),ordered_when_known(se,je))
  +runtime = Bool.pick(Maybe<&2,Nat>,bounds_match,I.elapsed(ss,se),None{})
  +job = W.field(record,"jobEvidence")
  +step = W.field(record,"stepEvidence")
  +job_result = W.field(record,"jobConclusion")
  +step_result = W.field(record,"stepConclusion")
  +identified = Bool.and(String.eq(job,"identified"),String.eq(step,"identified"))
  +eligible = Bool.and(Nat.is_eq(attempt,1n),Bool.and(identified,Bool.and(String.eq(job_result,"success"),String.eq(step_result,"success"))))
  +last = I.clock(record,"lastJobCompletedMs",cutoff)
  +inventory = I.inventory(W.at(record,"jobs"),cutoff)
  Receipt{run,attempt,W.field(record,"headSha"),observed,created,
    W.field(record,"attemptConclusion"),ac,as,I.clock(record,"attemptUpdatedMs",cutoff),
    last,I.elapsed(ac,as),
    job,W.field(record,"jobId"),job_result,jc,js,je,I.elapsed(jc,js),I.elapsed(js,je),
    step,W.clock(record,"stepNumber"),step_result,ss,se,runtime,Bool.pick(Maybe<&2,Nat>,eligible,runtime,None{}),
    Bool.pick(Maybe<&2,Nat>,Nat.is_eq(attempt,1n),I.elapsed(Some{created},last),None{}),
    inventory,I.summary(inventory,last),
    W.field(W.at(ref,"labels"),"plow_hour"),W.field(ref,"timestampNs"),W.field(ref,"lineSha256")}

def choose_exact(comparison: Bool & Bool & Bool, +at: Nat, old: String, prior: Receipt,
    seen: Nat, key: String, next: Receipt) -> Revision:
  match comparison:
    case (True{},_,_): Exact{seen,key,next}
    case (False{},True{},False{}): Conflict{at}
    case _: Exact{at,old,prior}

def choose_revision(previous: Revision, +seen: Nat, +key: String, +next: Receipt) -> Revision:
  match previous:
    case Missing{}: Exact{seen,key,next}
    case Conflict{+at}: Bool.pick(Revision,Nat.is_gt(seen,at),Exact{seen,key,next},Conflict{at})
    case Exact{+at,+old,prior}:
      choose_exact((Nat.is_gt(seen,at),Nat.is_eq(seen,at),String.eq(key,old)),at,old,prior,seen,key,next)

def insert(found: Map<&2,Revision> & Revision, key: String, seen: Nat, id: String, row: Receipt) -> Map<&2,Revision>:
  match found:
    case (revisions,prior): Map.set(&2,Revision,revisions,key,choose_revision(prior,seen,id,row))

def in_window(+at: Nat, start: Nat, cutoff: Nat) -> Bool:
  Bool.and(Nat.is_ge(at,start),Nat.is_lt(at,cutoff))

def update(valid: Bool, revisions: Map<&2,Revision>, +key: String,
    seen: Nat, id: String, row: Receipt, rejected: Nat) -> Index:
  match valid:
    case True{}: Index{insert(Map.get(Revision,Missing{},revisions,key),key,seen,id,row),rejected}
    case False{}: Index{revisions,Nat.add(rejected,1n)}

def admit(inside: Bool, +record: W.Value, ref: W.Value, +run: String, +nth: Nat,
    at: Nat, +seen: Nat, cutoff: Nat, run_number: Nat, revisions: Map<&2,Revision>, rejected: Nat) -> Index:
  match inside:
    case False{}: Index{revisions,rejected}
    case True{}:
      +id = W.field(record,"eventId")
      +key = W.key(run,Nat.show(nth))
      +valid = Bool.and(W.named(id),Bool.and(Nat.is_gt(run_number,0n),Bool.and(Nat.is_gt(nth,0n),Nat.is_le(nth,1000n))))
      update(valid,revisions,key,seen,id,receipt(record,ref,run,nth,at,seen,cutoff),rejected)

def parsed_run(parsed: Maybe<&2,Nat> & Maybe<&2,Nat> & Maybe<&2,Nat> & Maybe<&2,Nat>,
    state: Index, record: W.Value, ref: W.Value, run: String, from: Nat, +cutoff: Nat) -> Index:
  match parsed state:
    case (Some{run_number},Some{nth},Some{+at},Some{+observed}) Index{revisions,rejected}:
      admit(Bool.and(in_window(at,from,cutoff),Nat.is_le(observed,cutoff)),record,ref,run,nth,at,observed,
        cutoff,run_number,revisions,rejected)
    case _ Index{revisions,rejected}: Index{revisions,Nat.add(rejected,1n)}

def accept(+record: W.Value, ref: W.Value, from: Nat, cutoff: Nat, map: Index) -> Index:
  +run = W.field(record,"runId")
  parsed_run((Nat.read(run),Nat.read(W.field(record,"attempt")),W.clock(record,"runCreatedMs"),W.clock(record,"observedMs")),
    map,record,ref,run,from,cutoff)

def scoped(in_scope: Bool, row: W.Value, ref: W.Value, from: Nat, cutoff: Nat, map: Index) -> Index:
  match in_scope:
    case True{}: accept(row,ref,from,cutoff,map)
    case False{}: map

def ingest(+envelope: W.Value, from: Nat, cutoff: Nat, map: Index) -> Index:
  +row = W.at(envelope,"record")
  +ref = W.at(envelope,"reference")
  +in_scope = Bool.and(String.eq(W.field(W.at(ref,"labels"),"plow_source"),"github_history"),
    Bool.and(String.eq(W.field(row,"repository"),"tryapparent/plow"),
      Bool.and(String.eq(W.field(row,"kind"),"github_actions_platform_verifier"),String.eq(W.field(row,"workflowId"),"434142952"))))
  scoped(in_scope,row,ref,from,cutoff,map)

def index(rows: List<&2,W.InputRow>, +from: Nat, +cutoff: Nat, state: Index) -> Index:
  match rows:
    case []: state
    case W.InputRow{_,value} <> tail: index(tail,from,cutoff,ingest(value,from,cutoff,state))

type Results is Data:
  Results{receipts: List<&2,Receipt>, conflicts: Nat, low: Nat, high: Nat, days: T.Days}

def record_result(+row: Receipt, state: Results) -> Results:
  match row state:
    case Receipt{run,nth,_,_,+at,_,_,_,_,_,_,job,_,outcome,_,_,_,_,_,step,_,_,_,_,clock,sample,_,_,_,_,_,_}
        Results{receipts,conflicts,+low,high,days}:
      Results{row <> receipts,conflicts,Bool.pick(Nat,Nat.is_eq(low,0n),at,Nat.min(at,low)),Nat.max(at,high),
        T.add(days,at,run,nth,job,outcome,step,clock,sample)}

def collect(rows: List<&2,Revision>, state: Results) -> Results:
  match rows state:
    case [] state: state
    case Exact{_,_,row} <> tail state: collect(tail,record_result(row,state))
    case Conflict{_} <> tail Results{receipts,count,low,high,days}:
      collect(tail,Results{receipts,Nat.add(count,1n),low,high,days})
    case Missing{} <> tail state: collect(tail,state)

def nonzero(+value: Nat) -> Maybe<&2,Nat>:
  Bool.pick(Maybe<&2,Nat>,Nat.is_gt(value,0n),Some{value},None{})

def first_attempts(receipts: List<&2,Receipt>) -> List<&2,C.Run>:
  match receipts:
    case []: []
    case Receipt{run,1n,_,_,created,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,sample,_,_,_,_,_,_} <> rest:
      C.Run{created,run,sample} <> first_attempts(rest)
    case _ <> rest: first_attempts(rest)

def output(results: Results, +start: Nat, cutoff: Nat, partial: Bool, rejected: Nat) -> Report:
  match results:
    case Results{+receipts,conflicts,low,high,days}:
      Report{start,cutoff,partial,rejected,conflicts,nonzero(low),nonzero(high),T.series(days,start,7n),receipts,C.report(first_attempts(receipts))}

def report(+start: Nat, cutoff: Nat, partial: Bool, indexed: Index) -> Report:
  match indexed:
    case Index{revisions,rejected}:
      output(collect(Map.values(&2,Revision,revisions),Results{[],0n,0n,0n,T.empty()}),start,cutoff,partial,rejected)

def checked(valid: Bool, +start: Nat, +cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  match valid:
    case False{}: Rejected{}
    case True{}: report(start,cutoff,partial,index(rows,start,cutoff,Index{Map.new(&2,Revision),0n}))

def parse(start: Maybe<&2,Nat>, cutoff: Maybe<&2,Nat>, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  match start cutoff:
    case Some{+a} Some{+b}:
      checked(Bool.and(Nat.is_eq(a,T.day_start(a)),Bool.and(Nat.is_lt(a,b),Nat.is_eq(T.day_start(b),Nat.add(a,518400000n)))),
        a,b,partial,rows)
    case _ _: Rejected{}

def ci_verifier_v1(start: String, cutoff: String, partial: Bool, rows: List<&2,W.InputRow>) -> Report:
  parse(Nat.read(start),Nat.read(cutoff),partial,rows)
