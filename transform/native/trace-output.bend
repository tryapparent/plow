import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ../thread-trace.bend as T
import ../thread-trace/timing-gaps.bend as Gaps
import ../thread-command-links.bend as Link
import ../critical-path/main.bend as Critical
import ../runtime/file-reads.bend as Reads
import ../runtime/repository-revisits.bend as Revisit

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

def file_read(value: Reads.ReadTotal) -> V.Json:
  match value:
    case Reads.ReadTotal{run,path,count,from,to}:
      J.obj([("run",J.str(run)),("path",J.str(path)),("count",O.number(count)),
        ("from",O.number(from)),("to",O.number(to))])

def thread_reads(value: Reads.ThreadReads) -> V.Json:
  match value:
    case Reads.ThreadReads{thread,_,reads}:
      J.obj([("threadKey",J.str(thread)),("reads",O.array(~Reads.ReadTotal,~file_read,reads))])
def timing_gap(value: Gaps.TimingGap) -> V.Json:
  match value:
    case Gaps.TimingGap{reason,count}:
      J.obj([("reason",J.str(reason)),("count",O.number(count))])

def thread_trace(value: T.PublishedThread) -> V.Json:
  match value:
    case T.PublishedThread{threadKey,spans,unknown,critical_path,gaps}:
      J.obj([
        ("threadKey",J.str(threadKey)),
        ("spans",O.array(~Link.Span,~span,spans)),
        ("unknown",O.number(unknown)),
        ("criticalPath",O.array(~Critical.Interval,~interval,critical_path)),
        ("timingGaps",O.array(~Gaps.TimingGap,~timing_gap,gaps))])

def revisit(value: Revisit.Revisit) -> V.Json:
  match value:
    case Revisit.Revisit{repository,path,threads,runs,rereads,thread,run,from,to}:
      J.obj([("repository",J.str(repository)),("path",J.str(path)),("threads",O.number(threads)),
        ("runs",O.number(runs)),("rereads",O.number(rereads)),("threadKey",J.str(thread)),("run",J.str(run)),
        ("from",O.number(from)),("to",O.number(to))])

def publication(value: T.Publication) -> V.Json:
  match value:
    case T.Publication{version,windowStartMs,cutoffMs,partial,ciPartial,unlinkedCodex,+threads}:
      +reads = Reads.threads(threads)
      J.obj([
        ("version",O.number(version)),
        ("windowStartMs",O.number(windowStartMs)),
        ("cutoffMs",O.number(cutoffMs)),
        ("partial",J.bool(partial)),
        ("fileReads",O.array(~Reads.ThreadReads,~thread_reads,reads)),
        ("repositoryRevisits",O.array(~Revisit.Revisit,~revisit,Revisit.report(reads))),
        ("ciPartial",J.bool(ciPartial)),
        ("unlinkedCodex",O.number(unlinkedCodex)),
        ("threads",O.array(~T.PublishedThread,~thread_trace,threads))])
