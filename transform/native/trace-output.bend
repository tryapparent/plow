import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ../thread-trace.bend as T
import ../thread-command-links.bend as Link
import ../critical-path/main.bend as Critical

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

def interval(value: Critical.Interval) -> V.Json:
  match value:
    case Critical.Interval{classification,start,end}:
      J.obj([("classification",J.str(classification)),("start",O.number(start)),("end",O.number(end))])

def thread_trace(value: T.PublishedThread) -> V.Json:
  match value:
    case T.PublishedThread{threadKey,spans,unknown,critical_path}:
      J.obj([
        ("threadKey",J.str(threadKey)),
        ("spans",O.array(~Link.Span,~span,spans)),
        ("unknown",O.number(unknown)),
        ("criticalPath",O.array(~Critical.Interval,~interval,critical_path))])

def publication(value: T.Publication) -> V.Json:
  match value:
    case T.Publication{version,windowStartMs,cutoffMs,partial,ciPartial,unlinkedCodex,threads}:
      J.obj([
        ("version",O.number(version)),
        ("windowStartMs",O.number(windowStartMs)),
        ("cutoffMs",O.number(cutoffMs)),
        ("partial",J.bool(partial)),
        ("ciPartial",J.bool(ciPartial)),
        ("unlinkedCodex",O.number(unlinkedCodex)),
        ("threads",O.array(~T.PublishedThread,~thread_trace,threads))])
