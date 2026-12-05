import Base

type Slice is Data:
  Slice{kind: String, start: Nat, end: Nat, pull: String}

type Run is Data:
  Run{status: String, start: Nat, end: Nat}

type Trace is Data:
  Trace{start: Nat, cutoff: Nat, partial: Bool, ci_partial: Bool, diagnostics: Bool, conflicts: Nat, capped: Bool}

type GapWindow is Data:
  GapWindow{start: Nat, end: Nat}
type Session is Data:
  Session{scope: String, unknown: Nat, bounded_gaps: Bool, gaps: List<&2,GapWindow>,
    runs: List<&2,Run>, delivered: Bool, slices: List<&2,Slice>}

type Totals is Data:
  Totals{active: Nat, ci: Nat, linked_ci: Nat, process: Nat, pulls: List<&2,String>}

type Cohort is Data:
  Cohort{observed: Nat, usable: Nat, delivered: Nat, wait_sessions: Nat, ci: Nat, linked_ci: Nat, process: Nat, pulls: List<&2,String>}

type Score is Data:
  Score{plant: Nat, quality: Nat}
type Decision is Data:
  Decision{choice: String, next_action: String, plow_case: String, plant_case: String, caveat: String}

type Readout is Data:
  Readout{policy: String, horizon: String, observed: Nat, usable: Nat, delivered: Nat, wait_sessions: Nat,
    complete: Bool, ci_wait_ms: Nat, linked_ci_wait_ms: Nat, process_wait_ms: Nat, pull_count: Nat, pull_urls: List<&2,String>,
    decision_basis: String, decision: Decision}

def clip(+start: Nat, +end: Nat, +from: Nat, +to: Nat) -> Nat:
  Nat.sub(Bool.pick(Nat, Nat.is_le(end, to), end, to),
    Bool.pick(Nat, Nat.is_ge(start, from), start, from))

def add_pull(+pull: String, +pulls: List<&2,String>) -> List<&2,String>:
  Bool.pick(List<&2,String>, Bool.or(String.is_empty(pull), List.contains(~String, ~String.eq, pulls, pull)),
    pulls, pull <> pulls)

def add_slice(kind: String, +elapsed: Nat, +pull: String, totals: Totals) -> Totals:
  match kind totals:
    case "ci_wait" Totals{active,ci,linked,process,pulls}:
      Totals{active,Nat.add(ci,elapsed),
        Nat.add(linked,Bool.pick(Nat,String.is_empty(pull),0n,elapsed)),process,add_pull(pull,pulls)}
    case "process_wait" Totals{active,ci,linked,process,pulls}:
      Totals{active,ci,linked,Nat.add(process,elapsed),pulls}
    case "model_call" Totals{active,ci,linked,process,pulls}:
      Totals{Nat.add(active,elapsed),ci,linked,process,pulls}
    case "tool_call" Totals{active,ci,linked,process,pulls}:
      Totals{Nat.add(active,elapsed),ci,linked,process,pulls}
    case "command_execution" Totals{active,ci,linked,process,pulls}:
      Totals{Nat.add(active,elapsed),ci,linked,process,pulls}
    case _ totals: totals

def sum_slices(rows: List<&2,Slice>, +from: Nat, +to: Nat, totals: Totals) -> Totals:
  match rows:
    case []: totals
    case Slice{kind,start,end,pull} <> rest:
      sum_slices(rest,from,to,add_slice(kind,clip(start,end,from,to),pull,totals))

def merge_pulls(new: List<&2,String>, seen: List<&2,String>) -> List<&2,String>:
  match new:
    case []: seen
    case pull <> rest: merge_pulls(rest,add_pull(pull,seen))

def increment(value: Bool) -> Nat:
  Bool.pick(Nat,value,1n,0n)

def add_session(cohort: Cohort, totals: Totals, observed: Bool, +usable: Bool, delivered: Bool) -> Cohort:
  match cohort totals:
    case Cohort{observed_count,usable_count,delivered_count,wait_sessions,ci_sum,linked_sum,process_sum,pulls}
         Totals{active,ci,+linked,process,session_pulls}:
      +measured = Bool.and(usable,Nat.is_lt(0n,active))
      Cohort{Nat.add(observed_count,increment(observed)),
        Nat.add(usable_count,increment(measured)),
        Nat.add(delivered_count,increment(Bool.and(measured,delivered))),
        Nat.add(wait_sessions,increment(Nat.is_ge(linked,120000n))),Nat.add(ci_sum,ci),Nat.add(linked_sum,linked),
        Nat.add(process_sum,process),merge_pulls(session_pulls,pulls)}

def bounded_runs(rows: List<&2,Run>, +from: Nat, +to: Nat) -> Bool:
  match rows:
    case []: True{}
    case Run{status,start,end} <> rest:
      Bool.and(Bool.and(Bool.not(String.eq(status,"running")),Bool.and(Nat.is_ge(start,from),Nat.is_le(end,to))),
        bounded_runs(rest,from,to))

def overlaps_gap(rows: List<&2,GapWindow>, +from: Nat, +to: Nat) -> Bool:
  match rows:
    case []: False{}
    case GapWindow{+start,+end} <> rest:
      +overlap = Bool.and(Bool.or(Nat.is_eq(start,0n),Nat.is_lt(start,to)),
        Bool.or(Nat.is_eq(end,0n),Nat.is_lt(from,end)))
      Bool.or(overlap,overlaps_gap(rest,from,to))

def summarize(rows: List<&2,Session>, +from: Nat, +to: Nat, result: Cohort) -> Cohort:
  match rows:
    case []: result
    case Session{scope,unknown,bounded_gaps,gaps,runs,delivered,slices} <> rest:
      +observed = String.eq(scope,"matched")
      +timing_complete = Bool.pick(Bool,bounded_gaps,Bool.not(overlaps_gap(gaps,from,to)),Nat.is_eq(unknown,0n))
      summarize(rest,from,to,add_session(result,sum_slices(slices,from,to,Totals{0n,0n,0n,0n,[]}),
        observed,Bool.and(observed,Bool.and(bounded_runs(runs,from,to),timing_complete)),delivered))

def trace_complete(trace: Trace, from: Nat, to: Nat) -> Bool:
  match trace:
    case Trace{start,cutoff,partial,ci_partial,diagnostics,conflicts,capped}:
      Bool.and(Bool.not(Bool.or(partial,Bool.or(ci_partial,capped))),
        Bool.and(Bool.and(diagnostics,Nat.is_eq(conflicts,0n)),
          Bool.and(Nat.is_ge(from,start),Nat.is_le(to,cutoff))))

def propose(observed: Bool, qualified: Bool, repeated_ci: Bool, product_case: Bool) -> Decision:
  match observed qualified repeated_ci product_case:
    case False{} _ _ _:
      Decision{"abstain","Select observed agent sessions in Thread Details and use a window within the trace publication.",
        "There is no matching session evidence to prioritize delivery work.",
        "There is no matching session evidence to support spending this block on product.",
        "A known repository does not establish that these sessions were observed."}
    case True{} False{} _ _:
      Decision{"abstain","Check which selected sessions have incomplete clocks, missing traces, or runs outside the requested window. Then retry with two covered sessions.",
        "Review any observed waits in their waterfalls before treating them as recurring friction.",
        "Keep a small product change ready while you recover the missing session evidence.",
        "The selected history cannot support either choice. Coverage gaps can hide waits and work."}
    case True{} True{} True{} _:
      Decision{"plow","Open the linked PR waits from two sessions. Compare queue, job execution, and any time after checks ended. Pick one recurring cause or stop after one work block.",
        "Confirmed PR check waits crossed the intervention threshold in multiple sessions and affected distinct PRs.",
        "Keep a small product change ready. If the receipts point to independent one-offs, use the next block to ship it.",
        "Credited wait is agent-session time and can overlap across sessions. Cause, savings, and unpriced costs are unknown."}
    case True{} True{} False{} True{}:
      Decision{"plant","Ship the next small product change. Keep its session and delivery receipt for the next comparison.",
        "Review the observed waits if they start recurring across sessions.",
        "At least two covered sessions have linked merges. Observed PR check waits and generic process waits were each below five minutes in this cohort.",
        "This applies to the selected sessions and one working day. Prices can be incomplete, and a merge leaves rollout and access unverified."}
    case True{} True{} False{} False{}:
      Decision{"abstain","Inspect the longest credited wait in the session waterfalls, or select sessions with linked delivery outcomes if the waits are brief.",
        "The observed waits merit inspection where long. They do not identify the same delivery problem across sessions.",
        "The selected sessions give limited evidence for repeating the current delivery mechanics.",
        "A generic process wait measures an observed block. It does not identify the process runtime or cause."}

def recovery_eligible(decision: Decision, score: Maybe<&2,Score>) -> Bool:
  match decision score:
    case Decision{"abstain",_,_,_,_} Some{Score{plant,quality}}:
      Bool.and(Nat.is_lt(plant,5000n),Nat.is_lt(quality,7500n))
    case _ _: False{}

def recover(decision: Decision, needs_recovery: Bool) -> Decision:
  match decision needs_recovery:
    case Decision{_,_,_,plant_case,_} True{}:
      Decision{"plow","Use the next work block to recover missing repository timing and spend evidence. Recheck the score when data quality reaches at least 75%.",
        "The published Plant score is below 50% and repository data quality is below 75%.",
        plant_case,
        "This provisional decision uses the latest repository score. The selected sessions provide insufficient evidence to rank delivery bottlenecks."}
    case decision False{}: decision

def summarize_readout(cohort: Cohort, +complete: Bool, +requested: Nat, score: Maybe<&2,Score>) -> Readout:
  match cohort:
    case Cohort{+observed,+usable,+delivered,+wait_sessions,+ci,+linked,+process,+pulls}:
      +pull_count = List.length(&2,String,pulls)
      +decision = propose(Nat.is_lt(0n,observed),
          Bool.and(complete,Bool.and(Nat.is_eq(usable,requested),Nat.is_ge(usable,2n))),
          Bool.and(Nat.is_ge(wait_sessions,2n),Bool.and(Nat.is_ge(pull_count,2n),Nat.is_ge(linked,600000n))),
          Bool.and(Nat.is_ge(delivered,2n),Bool.and(Nat.is_lt(ci,300000n),Nat.is_lt(process,300000n))))
      +needs_recovery = recovery_eligible(decision,score)
      Readout{"session-plow-or-plant-v1","next working day",observed,usable,delivered,wait_sessions,complete,ci,linked,process,pull_count,pulls,
        Bool.pick(String,needs_recovery,"repository_coverage","session_evidence"),recover(decision,needs_recovery)}

def decide(rows: List<&2,Session>, +from: Nat, +to: Nat, trace: Trace, requested: Nat, score: Maybe<&2,Score>) -> Readout:
  summarize_readout(summarize(rows,from,to,Cohort{0n,0n,0n,0n,0n,0n,0n,[]}),trace_complete(trace,from,to),requested,score)
