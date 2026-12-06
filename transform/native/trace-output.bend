import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ../thread-trace.bend as T
import ../thread-trace/command-stages.bend as Stages
import ../thread-trace/spend/run-bindings.bend as Bindings
import ../thread-trace/timing-gaps.bend as Gaps
import ../thread-command-links.bend as Link
import ../critical-path/main.bend as Critical
import ../runtime/file-reads.bend as Reads

def span(value: Link.Span) -> V.Json:
  match value:
    case Link.Span{id,parent,name,source,evidenceId,status,start,end,url,tool_name,tool_input,_,classification,activity}:
      J.obj([
        ("id",J.str(id)),
        ("parent",J.str(parent)),
        ("name",J.str(name)),
        ("source",J.str(source)),
        ("evidenceId",J.str(evidenceId)),
        ("status",J.str(status)),
        ("start",O.number(start)),
        ("end",O.number(end)),
        ("url",J.str(url)),
        ("toolName",J.str(tool_name)),
        ("toolInput",J.str(tool_input)),
        ("classification",J.str(classification)),
        ("activityClassification",J.str(activity))])

def operation_field(operation: String) -> List<&1,String & V.Json>:
  match operation:
    case "": []
    case name: [("operation",J.str(name))]

def investigation_field(label: String) -> List<&1,String & V.Json>:
  match label:
    case "": []
    case name: [("investigation",J.str(name))]

def estimate_fields(estimated: Bool, +label: String) -> List<&1,String & V.Json>:
  Bool.pick(List<&1,String & V.Json>,estimated,("estimated",J.bool(True{})) <> investigation_field(label),investigation_field(label))

def interval(value: Critical.Interval) -> V.Json:
  match value:
    case Critical.Interval{classification,start,end,span,operation,estimated,investigation}:
      J.obj(("classification",J.str(classification)) <> ("start",O.number(start)) <>
        ("end",O.number(end)) <> ("spanId",J.str(span)) <>
        List.append(&1,String & V.Json,operation_field(operation),
          estimate_fields(estimated,investigation)))

def file_read(value: Reads.ReadTotal) -> V.Json:
  match value:
    case Reads.ReadTotal{run,path,count,from,to}:
      J.obj([("run",J.str(run)),("path",J.str(path)),("count",O.number(count)),
        ("from",O.number(from)),("to",O.number(to))])

def thread_reads(value: Reads.ThreadReads) -> V.Json:
  match value:
    case Reads.ThreadReads{thread,reads}:
      J.obj([("threadKey",J.str(thread)),("reads",O.array(~Reads.ReadTotal,~file_read,reads))])
def timing_gap(value: Gaps.TimingGap) -> V.Json:
  match value:
    case Gaps.TimingGap{reason,count}:
      J.obj([("reason",J.str(reason)),("count",O.number(count))])

def gap_window(value: Gaps.GapBounds) -> V.Json:
  match value:
    case Gaps.GapBounds{from,to}: J.obj([("fromMs",O.number(from)),("toMs",O.number(to))])

def gap_origin(value: Gaps.Scope) -> V.Json:
  match value:
    case Gaps.Scope{scope,repo,head}:
      J.obj([("scope",J.str(scope)),("repository",J.str(repo)),("headSha",J.str(head))])

def command_stages(value: Stages.Entry) -> V.Json:
  match value:
    case Stages.Entry{id,outline,_}: J.obj([("spanId",J.str(id)),("outline",J.str(outline))])

def command_stage_field(stages: List<&2,Stages.Entry>) -> List<&1,String & V.Json>:
  match stages:
    case []: []
    case _: [("commandStages",O.array(~Stages.Entry,~command_stages,stages))]

def thread_trace(value: T.PublishedThread) -> V.Json:
  match value:
    case T.PublishedThread{threadKey,spans,unknown,critical_path,gaps,windows,stages,spend,origins}:
      J.obj(("threadKey",J.str(threadKey)) <>
        ("spans",O.array(~Link.Span,~span,spans)) <>
        ("unknown",O.number(unknown)) <>
        ("criticalPath",O.array(~Critical.Interval,~interval,critical_path)) <>
        ("timingGaps",O.array(~Gaps.TimingGap,~timing_gap,gaps)) <>
        ("timingGapWindows",O.array(~Gaps.GapBounds,~gap_window,windows)) <>
        ("timingGapOrigins",O.array(~Gaps.Scope,~gap_origin,origins)) <>
        ("spendParts",O.array(~Critical.Interval,~interval,spend)) <> command_stage_field(stages))

def run_binding(value: Bindings.Binding) -> V.Json:
  match value:
    case Bindings.Binding{thread,run,session,start,end,through,complete}:
      J.obj([("threadKey",J.str(thread)),("runKey",J.str(run)),("sessionId",J.str(session)),
        ("startMs",O.number(start)),("endMs",O.number(end)),("observedThroughMs",O.number(through)),
        ("complete",J.bool(complete))])

def publication(value: T.Publication) -> V.Json:
  match value:
    case T.Publication{version,windowStartMs,cutoffMs,partial,ciPartial,unlinkedCodex,+threads,bindings}:
      J.obj([
        ("version",O.number(version)),
        ("windowStartMs",O.number(windowStartMs)),
        ("cutoffMs",O.number(cutoffMs)),
        ("partial",J.bool(partial)),
        ("fileReads",O.array(~Reads.ThreadReads,~thread_reads,Reads.threads(threads))),
        ("ciPartial",J.bool(ciPartial)),
        ("unlinkedCodex",O.number(unlinkedCodex)),
        ("threads",O.array(~T.PublishedThread,~thread_trace,threads)),
        ("runBindings",O.array(~Bindings.Binding,~run_binding,bindings))])
