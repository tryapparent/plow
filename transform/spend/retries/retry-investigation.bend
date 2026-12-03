import Base
import ../../runtime/json.bend as W
import ../../runtime/event.bend as E
import ../../activity-spans.bend as Sort
import ../../overview/activity-input.bend as Clocks
import ../ci-retries.bend as CI
import ../pricing.bend as P
import ../reconcile.bend as R
import ../report.bend as S
import ../report/claims.bend as Claims
import ./request-identity.bend as Request

type Witness is Data:
  Witness{actionAt: Nat, failed: CI.Receipt, recovered: CI.Receipt, requestedAttempt: String}

type Link is Data:
  Link{repository: String, workflow: String, run: String, head: String, amount: Maybe<&2,Nat>, witness: Witness}
  Unlinked{reason: String}

type Receipt is Data:
  Receipt{session: String, event: String, priced: Maybe<&2,Bool>, link: Link}

type Analysis is Data:
  Analysis{spend: S.Report, links: List<&2,Receipt>, runs: Map<&2,PreparedRun>, ambiguousRequests: Nat}

type Lookup is Data:
  Lookup{at: Nat, repo: String, run: String, attempt: String}
  UnknownLookup{}

def source_key(session: String, call: String, ref: E.Reference) -> String:
  W.key(session,W.key(call,Claims.locator_key(ref)))

def lookup(host: String, +repo: String, +run: String, attempt: String, at: Nat) -> Lookup:
  match host:
    case "github.com": Bool.pick(Lookup,Bool.and(W.named(repo),W.named(run)),Lookup{at,repo,run,attempt},UnknownLookup{})
    case _: UnknownLookup{}

def keep_lookup(lookup: Lookup, session: String, call: String, ref: E.Reference, table: Map<&2,Lookup>) -> Map<&2,Lookup>:
  match lookup:
    case UnknownLookup{}: table
    case value: Map.set(&2,Lookup,table,source_key(session,call,ref),value)

def lookup_index(claims: List<&2,Claims.Slot>, table: Map<&2,Lookup>) -> Map<&2,Lookup>:
  match claims:
    case []: table
    case Claims.Observed{Claims.Claim{session,at,_,"function_call",_,ref,+record}} <> rest:
      +target = W.at(record,"githubRunLookup")
      +decoded = lookup(W.field(target,"host"),W.field(target,"repo"),W.field(target,"runId"),W.field(target,"attempt"),at)
      lookup_index(rest,keep_lookup(decoded,session,W.field(record,"callId"),ref,table))
    case _ <> rest: lookup_index(rest,table)

def run_key(repo: String, run: String) -> String:
  W.key(repo,run)

def add_ci(found: Map<&2,List<&2,W.Value>> & List<&2,W.Value>, key: String, row: W.Value) -> Map<&2,List<&2,W.Value>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,W.Value>,table,key,row <> prior)

def partition_ci(valid: Bool, table: Map<&2,List<&2,W.Value>>, +key: String, row: W.Value) -> Map<&2,List<&2,W.Value>>:
  match valid:
    case False{}: table
    case True{}: add_ci(Map.get(List<&2,W.Value>,[],table,key),key,row)

def ci_index(rows: List<&2,W.Value>, table: Map<&2,List<&2,W.Value>>) -> Map<&2,List<&2,W.Value>>:
  match rows:
    case []: table
    case +row <> rest:
      +record = W.at(row,"record")
      +source = W.field(W.at(W.at(row,"reference"),"labels"),"plow_source")
      +kind = W.field(record,"kind")
      +repo = W.field(record,"repository")
      +run = W.field(record,"runId")
      +valid = Bool.and(String.eq(source,"github_history"),Bool.and(String.eq(kind,"github_actions_attempt"),
        Bool.and(W.named(repo),W.named(run))))
      ci_index(rest,partition_ci(valid,table,run_key(repo,run),row))

def complete_jobs(rows: List<&2,W.Value>) -> Bool:
  match rows:
    case []: True{}
    case row <> rest: Bool.and(W.flag(W.at(row,"record"),"jobsComplete"),complete_jobs(rest))

type ClocksSeen is Data:
  ClocksSeen{values: Map<&2,Nat>, conflict: Bool}

def keep_clock(found: Map<&2,Nat> & Nat, key: String, +at: Nat, +conflict: Bool) -> ClocksSeen:
  match found:
    case (table,+previous):
      +consistency = Bool.or(Nat.is_eq(previous,0n),Nat.is_eq(previous,at))
      ClocksSeen{Map.set(&2,Nat,table,key,at),Bool.or(conflict,Bool.not(consistency))}

def check_clock(at: Nat, +key: String, table: Map<&2,Nat>, conflict: Bool) -> ClocksSeen:
  match at:
    case 0n: ClocksSeen{table,conflict}
    case 1n+n: keep_clock(Map.get(Nat,0n,table,key),key,Nat.add(n,1n),conflict)

def replay_clock_conflict(rows: List<&2,W.Value>, state: ClocksSeen) -> Bool:
  match rows state:
    case [] ClocksSeen{_,conflict}: conflict
    case row <> rest ClocksSeen{table,conflict}:
      +record = W.at(row,"record")
      replay_clock_conflict(rest,check_clock(Clocks.clock(record,"lastJobCompletedMs"),W.field(record,"attempt"),table,conflict))

def before(a: CI.Attempt, b: CI.Attempt) -> Bool:
  match a b:
    case CI.Attempt{_,_,_,_,n,_,_,_} CI.Attempt{_,_,_,_,m,_,_,_}: Nat.is_lt(n,m)

type Validated is Data:
  Validated{rows: List<&2,CI.Attempt>}
  Rejected{reason: String}

def attempts(slots: List<&2,CI.AttemptSlot>, rows: List<&2,CI.Attempt>) -> Validated:
  match slots:
    case []: Validated{Sort.sort(~CI.Attempt,~before,rows)}
    case CI.Conflict{} <> _: Rejected{"ambiguous_attempt"}
    case CI.Observed{attempt} <> rest: attempts(rest,attempt <> rows)
    case _ <> rest: attempts(rest,rows)

def consistent(rows: List<&2,CI.Attempt>, +workflow: String, +head: String, +previous: Nat) -> String:
  match rows:
    case []: ""
    case CI.Attempt{_,w,_,h,_,_,0n,_} <> rest:
      Bool.pick(String,Bool.and(String.eq(workflow,w),String.eq(head,h)),
        W.prefer(consistent(rest,workflow,head,previous),"unknown_ci_clock"),"ambiguous_run")
    case CI.Attempt{_,w,_,h,_,_,+at,_} <> rest:
      +same = Bool.and(String.eq(workflow,w),String.eq(head,h))
      Bool.pick(String,same,Bool.pick(String,Nat.is_gt(at,previous),consistent(rest,workflow,head,at),
        "ambiguous_ci_clock"),"ambiguous_run")

type Episode is Data:
  Episode{failed: CI.Receipt, recovered: CI.Receipt, attempts: Map<&2,Bool>}

type PreparedRun is Data:
  PreparedRun{repository: String, workflow: String, run: String, head: String, episodes: List<&2,Episode>}
  Unavailable{reason: String}

def append_episode(failed: CI.Receipt, recovered: CI.Receipt, attempts: Map<&2,Bool>, rows: List<&2,Episode>) -> List<&2,Episode>:
  match failed:
    case CI.Receipt{0n,_,_}: rows
    case first: Episode{first,recovered,attempts} <> rows

def episodes(rows: List<&2,CI.Attempt>, failed: CI.Receipt, attempts: Map<&2,Bool>, result: List<&2,Episode>) -> List<&2,Episode>:
  match rows:
    case []: List.reverse(&2,Episode,result)
    case CI.Attempt{_,_,_,_,+number,"failure",clock,event} <> rest:
      start = CI.first_failure(failed,CI.Receipt{number,clock,event})
      episodes(rest,start,Map.set(&2,Bool,attempts,Nat.show(number),True{}),result)
    case CI.Attempt{_,_,_,_,+number,"success",clock,event} <> rest:
      +observed_attempts = Map.set(&2,Bool,attempts,Nat.show(number),True{})
      episodes(rest,CI.Receipt{0n,0n,""},Map.new(&2,Bool),
        append_episode(failed,CI.Receipt{number,clock,event},observed_attempts,result))
    case _ <> rest: episodes(rest,failed,attempts,result)

def prepare_run(status: String, jobs: Bool, rows: List<&2,CI.Attempt>, repo: String, workflow: String, run: String, head: String) -> PreparedRun:
  match status jobs:
    case "" True{}: PreparedRun{repo,workflow,run,head,episodes(rows,CI.Receipt{0n,0n,""},Map.new(&2,Bool),[])}
    case "" False{}: Unavailable{"unknown_ci_clock"}
    case _ _: Unavailable{status}

def from_first(first: List<&2,CI.Attempt>, +rows: List<&2,CI.Attempt>, jobs: Bool) -> PreparedRun:
  match first:
    case CI.Attempt{repo,+workflow,run,+head,_,_,_,_} <> _:
      prepare_run(consistent(rows,workflow,head,0n),jobs,rows,repo,workflow,run,head)
    case _: Unavailable{"unknown_ci_run"}

def verified(validated: Validated, jobs: Bool, clock_conflict: Bool) -> PreparedRun:
  match validated jobs clock_conflict:
    case _ _ True{}: Unavailable{"ambiguous_ci_clock"}
    case Rejected{reason} _ _: Unavailable{reason}
    case Validated{+rows} jobs _: from_first(rows,rows,jobs)

def prepare_evidence(+rows: List<&2,W.Value>, from: Nat, cutoff: Nat) -> PreparedRun:
  verified(attempts(Map.values(&2,CI.AttemptSlot,CI.read(rows,from,cutoff,Map.new(&2,CI.AttemptSlot))),[]),
    complete_jobs(rows),replay_clock_conflict(rows,ClocksSeen{Map.new(&2,Nat),False{}}))

def index_runs(groups: List<&2,List<&2,W.Value>>, +from: Nat, +cutoff: Nat,
    table: Map<&2,PreparedRun>) -> Map<&2,PreparedRun>:
  match groups:
    case []: table
    case [] <> rest: index_runs(rest,from,cutoff,table)
    case (+sample <> +tail) <> rest:
      +record = W.at(sample,"record")
      +key = run_key(W.field(record,"repository"),W.field(record,"runId"))
      index_runs(rest,from,cutoff,Map.set(&2,PreparedRun,table,key,prepare_evidence(sample <> tail,from,cutoff)))

def candidate(found: Map<&2,Bool> & Bool) -> Bool:
  match found:
    case (_,value): value

type Match is Data:
  Matched{witness: Witness}
  Unmatched{reason: String}

def choose_episode(within: Bool, attempts: Map<&2,Bool>, +explicit: String, at: Nat, first: CI.Receipt, end: CI.Receipt) -> Match:
  match within attempts explicit:
    case True{} _ "": Matched{Witness{at,first,end,""}}
    case True{} attempts +explicit:
      Bool.pick(Match,candidate(Map.get(Bool,False{},attempts,explicit)),Matched{Witness{at,first,end,explicit}},
        Unmatched{"unverified_attempt"})
    case _ _ _: Unmatched{"outside_recovery"}

def search(episodes: List<&2,Episode>, +at: Nat, +explicit: String) -> Match:
  match episodes:
    case []: Unmatched{"outside_recovery"}
    case Episode{CI.Receipt{first_attempt,+first_at,first_event},CI.Receipt{last_attempt,+last_at,last_event},attempts} <> rest:
      +within = Bool.and(Nat.is_lt(first_at,at),Nat.is_lt(at,last_at))
      Bool.pick(Match,Nat.is_lt(last_at,at),search(rest,at,explicit),
        choose_episode(within,attempts,explicit,at,CI.Receipt{first_attempt,first_at,first_event},
          CI.Receipt{last_attempt,last_at,last_event}))

def found_episode(result: Match, repo: String, workflow: String, run: String, head: String,
    estimate: Maybe<&2,Nat>) -> Link:
  match result:
    case Matched{witness}: Link{repo,workflow,run,head,estimate,witness}
    case Unmatched{reason}: Unlinked{reason}

def evaluate_run(found: Map<&2,PreparedRun> & PreparedRun, at: Nat, attempt: String, estimate: Maybe<&2,Nat>) -> Link:
  match found:
    case (_,Unavailable{reason}): Unlinked{reason}
    case (_,PreparedRun{repo,workflow,run,head,episodes}):
      found_episode(search(episodes,at,attempt),repo,workflow,run,head,estimate)

def action(found: Map<&2,Lookup> & Lookup, runs: Map<&2,PreparedRun>, estimate: Maybe<&2,Nat>) -> Link:
  match found:
    case (_,UnknownLookup{}): Unlinked{"unknown_literal_target"}
    case (_,Lookup{at,repo,run,attempt}):
      evaluate_run(Map.get(PreparedRun,Unavailable{"unknown_ci_run"},runs,run_key(repo,run)),at,attempt,estimate)

def price(price: P.Estimate) -> Maybe<&2,Nat>:
  match price:
    case P.Estimated{amount}: Some{amount}
    case _: None{}

def receipt(sample: S.Sample, lookups: Map<&2,Lookup>, runs: Map<&2,PreparedRun>) -> Receipt:
  match sample:
    case S.Sample{+session,_,event,_,R.Count{+estimate,False{}},_,Some{ref},_,Some{call},_}:
      Receipt{session,event,Some{P.priced(estimate)},action(Map.get(Lookup,UnknownLookup{},lookups,source_key(session,call,ref)),runs,price(estimate))}
    case S.Sample{session,_,event,_,R.Count{estimate,gap},_,_,_,_,_}:
      Receipt{session,event,Some{P.priced(estimate)},Unlinked{Bool.pick(String,gap,"no_reconciled_request","no_exact_action")}}
    case S.Sample{session,_,event,_,_,_,_,_,_,_}: Receipt{session,event,None{},Unlinked{"no_reconciled_request"}}

def unique_receipt(row: S.Sample, found: Map<&2,Request.RequestSlot> & Request.RequestSlot, lookups: Map<&2,Lookup>,
    runs: Map<&2,PreparedRun>, result: List<&2,Receipt>) -> List<&2,Receipt>:
  match found:
    case (_,Request.UniqueRequest{}): receipt(row,lookups,runs) <> result
    case _: result

def links(rows: List<&2,S.Sample>, +lookups: Map<&2,Lookup>, +runs: Map<&2,PreparedRun>, +slots: Map<&2,Request.RequestSlot>, result: List<&2,Receipt>) -> List<&2,Receipt>:
  match rows:
    case []: List.reverse(&2,Receipt,result)
    case S.Sample{+session,at,+event,ref,decision,activity,action_ref,usage,single,purpose} <> rest:
      links(rest,lookups,runs,slots,unique_receipt(S.Sample{session,at,event,ref,decision,activity,action_ref,usage,single,purpose},
        Map.get(Request.RequestSlot,Request.MissingRequest{},slots,W.key(session,event)),lookups,runs,result))

def linked_report(report: S.Report, lookups: Map<&2,Lookup>, +runs: Map<&2,PreparedRun>, index: Request.RequestIndex) -> Analysis:
  match report index:
    case S.Report{from,cutoff,partial,source_partial,unknown,+samples} Request.RequestIndex{slots,ambiguous}:
      Analysis{S.Report{from,cutoff,partial,source_partial,unknown,samples},links(samples,lookups,runs,slots,[]),runs,ambiguous}

def evaluate(+report: S.Report, lookups: Map<&2,Lookup>, runs: Map<&2,PreparedRun>) -> Analysis:
  match report:
    case S.Report{from,cutoff,partial,source_partial,unknown,+samples}:
      linked_report(S.Report{from,cutoff,partial,source_partial,unknown,samples},lookups,runs,
        Request.build(samples))

def evaluate_index(indexed: Claims.Index, runs: Map<&2,PreparedRun>, from: Nat, cutoff: Nat, partial: Bool) -> Analysis:
  match indexed:
    case Claims.Index{+slots,unknown}:
      evaluate(S.report_index(Claims.Index{slots,unknown},from,cutoff,partial),
        lookup_index(Map.values(&2,Claims.Slot,slots),Map.new(&2,Lookup)),runs)

def prepare_ci(ci: List<&2,W.Value>, from: Nat, cutoff: Nat) -> Map<&2,PreparedRun>:
  index_runs(Map.values(&2,List<&2,W.Value>,ci_index(ci,Map.new(&2,List<&2,W.Value>))),
    from,cutoff,Map.new(&2,PreparedRun))

def analyze(+from: Nat, +cutoff: Nat, partial: Bool, rows: List<&2,W.InputRow>, ci: List<&2,W.Value>) -> Analysis:
  evaluate_index(Claims.index(rows,Claims.Index{Map.new(&2,Claims.Slot),0n}),prepare_ci(ci,from,cutoff),from,cutoff,partial)
