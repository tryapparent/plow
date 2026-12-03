import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ../overview/lifecycle.bend as L
import ../overview/runtime.bend as R
import ../overview/overview-v1.bend as T

def phase(value: L.Phase) -> V.Json:
  match value:
    case L.Phase{phase,startMs,endMs}:
      J.obj([
        ("phase",J.str(phase)),
        ("startMs",O.optional(Nat,O.number,startMs)),
        ("endMs",O.optional(Nat,O.number,endMs))])

def active_thread(value: L.ActiveThread) -> V.Json:
  match value:
    case L.ActiveThread{threadKey,title,status,observedAtMs,phases}:
      J.obj([
        ("threadKey",J.str(threadKey)),
        ("title",O.optional(String,J.str,title)),
        ("status",J.str(status)),
        ("observedAtMs",O.number(observedAtMs)),
        ("phases",O.array(~L.Phase,~phase,phases))])

def observation(value: L.Metadata) -> V.Json:
  match value:
    case L.Metadata{thread,title,at}:
      J.obj([("threadKey",J.str(thread)),("title",O.optional(String,J.str,title)),("observedAtMs",O.number(at))])

def observations(publication: L.MetadataPublication) -> V.Json:
  match publication:
    case L.MetadataPublication{cutoff,threads}:
      J.obj([("cutoffMs",O.number(cutoff)),("threads",O.array(~L.Metadata,~observation,threads))])

def operation(value: R.Operation) -> V.Json:
  match value:
    case R.Operation{category,operation,runtimeMs,executionCount}:
      J.obj([
        ("category",J.str(category)),
        ("operation",J.str(operation)),
        ("runtimeMs",O.number(runtimeMs)),
        ("executionCount",O.number(executionCount))])

def bucket(value: R.Bucket) -> V.Json:
  match value:
    case R.Bucket{bucket,runtimeMs}:
      J.obj([
        ("bucket",J.str(bucket)),
        ("runtimeMs",O.number(runtimeMs))])

def decimal(value: R.Decimal) -> V.Json:
  match value:
    case R.Decimal{number}:
      V.JNum{number}

def work_share(value: R.WorkShare) -> V.Json:
  match value:
    case R.WorkShare{denominatorMs,measuredMs,gapMs,buckets,ratio,measuredThreadCount}:
      J.obj([
        ("denominatorMs",O.optional(Nat,O.number,denominatorMs)),
        ("measuredMs",O.optional(Nat,O.number,measuredMs)),
        ("gapMs",O.optional(Nat,O.number,gapMs)),
        ("buckets",O.array(~R.Bucket,~bucket,buckets)),
        ("ratio",O.optional(R.Decimal,decimal,ratio)),
        ("measuredThreadCount",O.number(measuredThreadCount))])

def encode_coverage(value: T.Coverage) -> V.Json:
  match value:
    case T.Coverage{partial,unknownRunClocks,conflictingActivityRecords,freshThreadObservations,staleThreadObservations,conflictingThreadObservations,lifecycleStatus,lifecycleFreshnessMs}:
      J.obj([
        ("partial",J.bool(partial)),
        ("unknownRunClocks",O.number(unknownRunClocks)),
        ("conflictingActivityRecords",O.number(conflictingActivityRecords)),
        ("freshThreadObservations",O.number(freshThreadObservations)),
        ("staleThreadObservations",O.number(staleThreadObservations)),
        ("conflictingThreadObservations",O.number(conflictingThreadObservations)),
        ("lifecycleStatus",J.str(lifecycleStatus)),
        ("lifecycleFreshnessMs",O.number(lifecycleFreshnessMs))])

def report(value: T.Report) -> V.Json:
  match value:
    case T.Rejected{}: V.JNull{}
    case T.Report{version,windowStartMs,cutoffMs,coverage,workShare,operations,activeThreads}:
      J.obj([
        ("version",O.number(version)),
        ("windowStartMs",O.number(windowStartMs)),
        ("cutoffMs",O.number(cutoffMs)),
        ("coverage",encode_coverage(coverage)),
        ("workShare",work_share(workShare)),
        ("operations",O.array(~R.Operation,~operation,operations)),
        ("activeThreads",O.array(~L.ActiveThread,~active_thread,activeThreads))])
