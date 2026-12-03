import Base
import ../activity.bend as A
import ../activity-ci.bend as CI
import ../activity-spans.bend as S
import ../thread-trace.bend as Trace
import ../thread-lifecycle.bend as Life
import ../runtime/json.bend as W
import ../runtime/transform-v1.bend as V
import ./ci-waits.bend as Waits
import ./wait-ci.bend as WaitCI
import ./main.bend as Critical
import ./summary.bend as Time
import ./observations.bend as Observed
import ../overview/anomalies.bend as Anomaly
import ./timeline.bend as Timeline
import ../spend/report.bend as Spend
import ../runtime/pair.bend as Pair
import ./trace-diagnostics.bend as Diagnostics

def prepare_trace_rows(indexed: A.Indexed, disputed_attempts: List<&2,S.Evidence>,
    partial: Bool, t3_partial: Bool, +ci_partial: Bool) -> Trace.PreparedRows & Nat:
  match indexed:
    case A.Indexed{+rows,+conflicts,lifecycle_disputed,ci_disputed,ownership_disputed}:
      +incomplete = Bool.or(partial,Nat.is_gt(conflicts,0n))
      +ci_gap = Bool.or(ci_partial,ci_disputed)
      +ownership_gap = Bool.or(ci_partial,ownership_disputed)
      +t3_gap = Bool.or(t3_partial,lifecycle_disputed)
      +attempts = A.classifiers(rows,"github_actions_attempt")
      links = S.concat(~S.Evidence,[A.classifiers(rows,"t3_ci_link"),A.classifiers(rows,"t3_pr_link")])
      +ci_rows = S.concat(~S.Evidence,[attempts,A.classifiers(rows,"github_actions_job"),A.classifiers(rows,"github_actions_step")])
      witnesses = S.concat(~S.Evidence,[attempts,disputed_attempts])
      +owners = CI.attempt_links(witnesses,links,Map.new(&2,CI.Link))
      +ci = Bool.pick(List<&2,S.Evidence>,ownership_gap,[],CI.joined(ci_rows,owners,[]))
      +context = Bool.pick(Map<&2,List<&2,S.Evidence>>,ownership_gap,Map.new(&2,List<&2,S.Evidence>),WaitCI.index(ci_rows,attempts,owners))
      +runs = A.classifiers(rows,"run")
      +triggers = Life.trigger_rows(rows,[])
      +gaps = Waits.gaps(Life.intervals(runs,triggers,t3_gap),
        Waits.index(A.classifiers(rows,"t3_pr_watch_result"),Map.new(&2,Waits.Receipt)),[])
      +local = S.concat(~S.Evidence,[runs,A.classifiers(rows,"operation"),triggers,gaps])
      (Trace.PreparedRows{runs,S.concat(~S.Evidence,[local,Waits.attach(ci,gaps)]),incomplete,ci_gap,context},conflicts)

def prepare_local(table: Map<&2,A.Receipt>, partial: Bool,
    t3_partial: Bool, ci_partial: Bool) -> Trace.PreparedRows & Nat:
  +receipts = Map.values(&2,A.Receipt,table)
  +indexed = A.selected(receipts,[],0n,False{},False{},False{})
  prepare_trace_rows(indexed,A.witnesses(receipts,[]),partial,t3_partial,ci_partial)

type TraceState is Data:
  TraceState{from: Nat, to: Nat, observed: Nat, receipts: Map<&2,A.Receipt>, codex: V.Input,
    partial: Bool, t3Partial: Bool, ciPartial: Bool}

def trace_start(from: Nat, to: Nat, observed: Nat) -> TraceState:
  TraceState{from,to,observed,Map.new(&2,A.Receipt),Trace.empty_codex(),False{},False{},False{}}

def trace_accept(state: TraceState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> TraceState:
  match state:
    case TraceState{+from,+to,+observed,receipts,codex,prior,prior_t3,prior_ci}:
      local calls = A.index(records,to,observed,receipts) V.index_rows(native,from,to,codex)
      TraceState{from,to,observed,local,calls,Bool.or(prior,partial),Bool.or(prior_t3,t3_partial),Bool.or(prior_ci,ci_partial)}

def publish_trace(prepared: Trace.PreparedRows & Nat, calls: List<&2,Pair.Call>, from: Nat, to: Nat) -> Trace.Publication & Nat:
  match prepared:
    case (local,conflicts): (Trace.publication(local,calls,from,to),conflicts)

def finish_trace(state: TraceState) -> Trace.Publication & Nat:
  match state:
    case TraceState{+from,+to,_,receipts,codex,partial,t3_partial,ci_partial}:
      local calls = prepare_local(receipts,partial,t3_partial,ci_partial) Trace.pair_codex(codex,from,to)
      publish_trace(local,calls,from,to)

def published_trace(result: Trace.Publication & Nat) -> Trace.Publication:
  match result:
    case (publication,_): publication

def trace_finish(state: TraceState) -> Trace.Publication:
  published_trace(finish_trace(state))

type TraceReportState is Data:
  TraceReportState{trace: TraceState, diagnostics: Diagnostics.State}

def trace_report_start(from: Nat, to: Nat, observed: Nat) -> TraceReportState:
  TraceReportState{trace_start(from,to,observed),Diagnostics.start()}

def trace_report_accept(state: TraceReportState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool, gaps: Maybe<&2,List<&2,Diagnostics.Gap>>) -> TraceReportState:
  match state:
    case TraceReportState{trace,diagnostics}:
      TraceReportState{trace_accept(trace,records,native,partial,t3_partial,ci_partial),Diagnostics.accept(diagnostics,gaps)}

def trace_report(result: Trace.Publication & Nat, diagnostics: Diagnostics.State) -> Diagnostics.Report:
  match result:
    case (publication,conflicts): Diagnostics.finish(publication,diagnostics,conflicts)

def trace_report_finish(state: TraceReportState) -> Diagnostics.Report:
  match state:
    case TraceReportState{trace,diagnostics}:
      trace_report(finish_trace(trace),diagnostics)

type RankedSummary is Data:
  RankedSummary{total: Time.Total, categories: List<&2,Time.Category>, points: List<&2,Time.Point>,
    anomalyRevision: String, anomalyCoverage: Anomaly.Coverage, anomalies: List<&2,Anomaly.Anomaly>,
    timeline: List<&2,Timeline.Lane>, timelinePartial: Bool}

type TimePublication is Data:
  TimePublication{version: Nat, windowStartMs: Nat, cutoffMs: Nat, partial: Bool, ciPartial: Bool, summary: RankedSummary}

type TimeState is Data:
  TimeState{trace: TraceState, origins: Map<&2,Observed.Origin>, spending: List<&2,W.InputRow>, spendPartial: Bool, spendSeen: Bool}

def time_start(from: Nat, to: Nat, observed: Nat) -> TimeState:
  TimeState{trace_start(from,to,observed),Map.new(&2,Observed.Origin),[],False{},False{}}

def time_accept(state: TimeState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool, rows: List<&2,W.InputRow>) -> TimeState:
  match state:
    case TimeState{trace,origins,spending,spend_partial,seen}:
      TimeState{trace_accept(trace,records,native,partial,t3_partial,ci_partial),Observed.index(rows,origins),spending,spend_partial,seen}

def time_usage(state: TimeState, rows: List<&2,W.InputRow>, partial: Bool) -> TimeState:
  match state:
    case TimeState{trace,origins,prior,prior_partial,_}:
      TimeState{trace,origins,S.concat(~W.InputRow,[prior,rows]),Bool.or(prior_partial,partial),True{}}

def paths(threads: List<&2,Trace.PublishedThread>, out: List<&2,List<&2,Critical.Interval>>) -> List<&2,List<&2,Critical.Interval>>:
  match threads:
    case []: List.reverse(&2,List<&2,Critical.Interval>,out)
    case Trace.PublishedThread{_,_,_,path,_} <> rest: paths(rest,path <> out)

def ranked(summary: Time.Summary, evaluation: Anomaly.Evaluation, timeline: List<&2,Timeline.Lane>, partial: Bool) -> RankedSummary:
  match summary evaluation:
    case Time.Summary{total,categories,points} Anomaly.Evaluation{coverage,anomalies}:
      RankedSummary{total,categories,points,String.append(Anomaly.time_revision(),"-codex-command-elapsed"),coverage,anomalies,timeline,partial}

type Credits is Data:
  Credits{rows: List<&2,Timeline.Credit>, partial: Bool}

def summarize(publication: Trace.Publication, origins: Map<&2,Observed.Origin>, spending: Credits, calls: List<&2,Pair.Call>) -> TimePublication:
  match publication spending:
    case Trace.Publication{version,+from,+to,+partial,+ci_partial,_,+threads} Credits{credits,spend_partial}:
      TimePublication{version,from,to,partial,ci_partial,
        ranked(Time.summary(S.concat(~Critical.Interval,paths(threads,[])),from,to),
          Anomaly.evaluate_time(Bool.or(partial,ci_partial),Observed.threads(threads,Observed.codex_commands(calls,(origins,[]))),from,to),
          Timeline.lanes(threads,Nat.sub(to,7200000n),to,credits,[]),Bool.or(spend_partial,Bool.or(partial,ci_partial)))}

def matched_spending(report: Spend.Report, runs: List<&2,S.Evidence>) -> Credits:
  match report:
    case Spend.Report{_,_,False{},_,_,samples}:
      Credits{Timeline.credits(samples,(Timeline.bindings(runs,Map.new(&2,List<&2,Timeline.Binding>)),[])),False{}}
    case _: Credits{[],True{}}

def finish_time(+local: Trace.PreparedRows, +calls: List<&2,Pair.Call>, +from: Nat, +to: Nat,
    origins: Map<&2,Observed.Origin>, spending: List<&2,W.InputRow>, spend_partial: Bool) -> TimePublication:
  match local:
    case Trace.PreparedRows{runs,_,_,_,_}:
      summarize(Trace.publication(local,calls,from,to),origins,
        matched_spending(Spend.report(Nat.sub(to,7200000n),to,spend_partial,spending),runs),calls)

def trace_rows(prepared: Trace.PreparedRows & Nat) -> Trace.PreparedRows:
  match prepared:
    case (local,_): local

def time_finish(state: TimeState) -> TimePublication:
  match state:
    case TimeState{TraceState{+from,+to,_,receipts,codex,partial,t3_partial,ci_partial},origins,spending,spend_partial,seen}:
      local calls = prepare_local(receipts,partial,t3_partial,ci_partial) Trace.pair_codex(codex,from,to)
      finish_time(trace_rows(local),calls,from,to,origins,spending,Bool.or(spend_partial,Bool.not(seen)))

def thread_traces(records: List<&2,S.Evidence>, native: List<&2,W.InputRow>, from: Nat, to: Nat, observed: Nat,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> Trace.Publication:
  trace_finish(trace_accept(trace_start(from,to,observed),records,native,partial,t3_partial,ci_partial))
