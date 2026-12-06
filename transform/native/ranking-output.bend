import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ../runtime/event.bend as E
import ../runtime/rank.bend as R
import ../runtime/transform-v1.bend as T

def reference_fields(value: E.Reference) -> List<&1,String & V.Json>:
  match value:
    case E.Reference{version,plowSource,plowHour,timestampNs,lineSha256}:
      [
        ("version",O.number(version)),
        ("plowSource",J.str(plowSource)),
        ("plowHour",J.str(plowHour)),
        ("timestampNs",J.str(timestampNs)),
        ("lineSha256",J.str(lineSha256))]

def reference(value: E.Reference) -> V.Json:
  J.obj(reference_fields(value))

def receipt(value: E.Receipt) -> V.Json:
  match value:
    case E.Receipt{eventId,kind,ref}:
      J.obj([
        ("eventId",J.str(eventId)),
        ("kind",J.str(kind)),
        ("reference",O.optional(E.Reference,reference,ref))])

def estimate(value: R.Estimate) -> V.Json:
  match value:
    case R.Estimate{occurrence,category,estimatedMs,windowEstimatedMs}:
      J.obj([
        ("occurrence",O.number(occurrence)),
        ("category",O.optional(String,J.str,category)),
        ("estimatedMs",O.number(estimatedMs)),
        ("windowEstimatedMs",O.number(windowEstimatedMs))])

def execution(value: R.Execution) -> V.Json:
  match value:
    case R.Execution{source,sessionId,invocationId,threadId,startMs,endMs,durationMs,windowRuntimeMs,clockKind,timingStatus,category,classificationStatus,receipts,estimateMethod,estimates}:
      J.obj([
        ("source",J.str(source)),
        ("sessionId",J.str(sessionId)),
        ("invocationId",J.str(invocationId)),
        ("threadId",O.optional(String,J.str,threadId)),
        ("startMs",O.optional(Nat,O.number,startMs)),
        ("endMs",O.optional(Nat,O.number,endMs)),
        ("durationMs",O.optional(Nat,O.number,durationMs)),
        ("windowRuntimeMs",O.optional(Nat,O.number,windowRuntimeMs)),
        ("clockKind",O.optional(String,J.str,clockKind)),
        ("timingStatus",J.str(timingStatus)),
        ("category",O.optional(String,J.str,category)),
        ("classificationStatus",J.str(classificationStatus)),
        ("receipts",O.array(~E.Receipt,~receipt,receipts)),
        ("estimateMethod",O.optional(String,J.str,estimateMethod)),
        ("estimates",O.array(~R.Estimate,~estimate,estimates))])

def ranking(value: R.Ranking) -> V.Json:
  match value:
    case R.Ranking{rank,category,runtimeMs,executionCount,affectedThreadCount}:
      J.obj([
        ("rank",O.number(rank)),
        ("category",J.str(category)),
        ("runtimeMs",O.number(runtimeMs)),
        ("executionCount",O.number(executionCount)),
        ("affectedThreadCount",O.number(affectedThreadCount))])

def encode_coverage(value: T.Coverage) -> V.Json:
  match value:
    case T.Coverage{activeThreadCount,executionCount,measuredExecutionCount,unknownTimingCount,unclassifiedExecutionCount,unattributedExecutionCount,invalidEvidenceCount,unplacedEvidenceCount,partial}:
      J.obj([
        ("activeThreadCount",O.number(activeThreadCount)),
        ("executionCount",O.number(executionCount)),
        ("measuredExecutionCount",O.number(measuredExecutionCount)),
        ("unknownTimingCount",O.number(unknownTimingCount)),
        ("unclassifiedExecutionCount",O.number(unclassifiedExecutionCount)),
        ("unattributedExecutionCount",O.number(unattributedExecutionCount)),
        ("invalidEvidenceCount",O.number(invalidEvidenceCount)),
        ("unplacedEvidenceCount",O.number(unplacedEvidenceCount)),
        ("partial",J.bool(partial))])

def report(value: T.Report) -> V.Json:
  match value:
    case T.Rejected{}: V.JNull{}
    case T.Report{version,windowStartMs,cutoffMs,executions,rankings,estimatedRankings,coverage}:
      J.obj([
        ("version",O.number(version)),
        ("windowStartMs",O.number(windowStartMs)),
        ("cutoffMs",O.number(cutoffMs)),
        ("executions",O.array(~R.Execution,~execution,executions)),
        ("rankings",O.array(~R.Ranking,~ranking,rankings)),
        ("estimatedRankings",O.array(~R.Ranking,~ranking,estimatedRankings)),
        ("coverage",encode_coverage(coverage))])
