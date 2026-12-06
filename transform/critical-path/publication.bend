import Base
import ../activity-spans.bend as S
import ../thread-trace.bend as Trace
import ../thread-trace/evidence.bend as Evidence
import ../runtime/json.bend as W
import ./main.bend as Critical
import ./summary.bend as Time
import ./observations.bend as Observed
import ../overview/anomalies.bend as Anomaly
import ./timeline.bend as Timeline
import ../spend/report.bend as Spend
import ../runtime/pair.bend as Pair
import ./trace-diagnostics.bend as Diagnostics

type TraceReportState is Data:
  TraceReportState{trace: Evidence.TraceState, diagnostics: Diagnostics.State}

def trace_report_start(from: Nat, to: Nat, observed: Nat) -> TraceReportState:
  TraceReportState{Evidence.trace_start(from,to,observed),Diagnostics.start()}

def trace_report_accept(state: TraceReportState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool, gaps: Maybe<&2,List<&2,Diagnostics.Gap>>) -> TraceReportState:
  match state:
    case TraceReportState{trace,diagnostics}:
      TraceReportState{Evidence.trace_accept(trace,records,native,partial,t3_partial,ci_partial),Diagnostics.accept(diagnostics,gaps)}

def trace_report(result: Trace.Publication & Nat, diagnostics: Diagnostics.State) -> Diagnostics.Report:
  match result:
    case (publication,conflicts): Diagnostics.finish(publication,diagnostics,conflicts)

def trace_report_finish(state: TraceReportState) -> Diagnostics.Report:
  match state:
    case TraceReportState{trace,diagnostics}:
      trace_report(Evidence.finish_trace(trace),diagnostics)

type RankedSummary is Data:
  RankedSummary{total: Time.Total, categories: List<&2,Time.Category>, points: List<&2,Time.Point>,
    anomalyRevision: String, anomalyCoverage: Anomaly.Coverage, anomalies: List<&2,Anomaly.Anomaly>,
    timeline: List<&2,Timeline.Lane>, timelinePartial: Bool}

type TimePublication is Data:
  TimePublication{version: Nat, windowStartMs: Nat, cutoffMs: Nat, partial: Bool, ciPartial: Bool, summary: RankedSummary}

type TimeState is Data:
  TimeState{trace: Evidence.TraceState, origins: Map<&2,Observed.Origin>, spending: List<&2,W.InputRow>, spendPartial: Bool, spendSeen: Bool}

def time_start(from: Nat, to: Nat, observed: Nat) -> TimeState:
  TimeState{Evidence.trace_start(from,to,observed),Map.new(&2,Observed.Origin),[],False{},False{}}

def time_accept(state: TimeState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool, rows: List<&2,W.InputRow>) -> TimeState:
  match state:
    case TimeState{trace,origins,spending,spend_partial,seen}:
      TimeState{Evidence.trace_accept(trace,records,native,partial,t3_partial,ci_partial),Observed.index(rows,origins),spending,spend_partial,seen}

def time_usage(state: TimeState, rows: List<&2,W.InputRow>, partial: Bool) -> TimeState:
  match state:
    case TimeState{trace,origins,prior,prior_partial,_}:
      TimeState{trace,origins,S.concat(~W.InputRow,[prior,rows]),Bool.or(prior_partial,partial),True{}}

def paths(threads: List<&2,Trace.PublishedThread>, out: List<&2,List<&2,Critical.Interval>>) -> List<&2,List<&2,Critical.Interval>>:
  match threads:
    case []: List.reverse(&2,List<&2,Critical.Interval>,out)
    case Trace.PublishedThread{_,_,_,path,_,_,_,_,_} <> rest: paths(rest,path <> out)

def ranked(summary: Time.Summary, evaluation: Anomaly.Evaluation, timeline: List<&2,Timeline.Lane>, partial: Bool) -> RankedSummary:
  match summary evaluation:
    case Time.Summary{total,categories,points} Anomaly.Evaluation{coverage,anomalies}:
      RankedSummary{total,categories,points,String.append(Anomaly.time_revision(),"-codex-command-elapsed"),coverage,anomalies,timeline,partial}

type Credits is Data:
  Credits{rows: List<&2,Timeline.Credit>, partial: Bool}

def summarize(publication: Trace.Publication, origins: Map<&2,Observed.Origin>, spending: Credits, calls: List<&2,Pair.Call>) -> TimePublication:
  match publication spending:
    case Trace.Publication{version,+from,+to,+partial,+ci_partial,_,+threads,_} Credits{credits,spend_partial}:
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
    case Trace.PreparedRows{runs,_,_,_,_,_}:
      summarize(Trace.publication(local,calls,from,to,False{}),origins,
        matched_spending(Spend.report(Nat.sub(to,7200000n),to,spend_partial,spending),runs),calls)

def trace_rows(prepared: Trace.PreparedRows & Nat) -> Trace.PreparedRows:
  match prepared:
    case (local,_): local

def finish_prepared(local: Trace.PreparedRows & Nat, +trace: Evidence.TraceState, origins: Map<&2,Observed.Origin>,
    spending: List<&2,W.InputRow>, partial: Bool) -> TimePublication:
  match trace:
    case Evidence.TraceState{+from,+to,_,_,codex,_,_,_,_,_,_}:
      finish_time(trace_rows(local),Trace.pair_codex(codex,from,to),from,to,origins,spending,partial)

def time_finish(state: TimeState) -> TimePublication:
  match state:
    case TimeState{+trace,origins,spending,spend_partial,seen}:
      finish_prepared(Evidence.prepare(trace),trace,origins,spending,Bool.or(spend_partial,Bool.not(seen)))
