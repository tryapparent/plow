import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../overview/pr-cycle-time.bend as T
import ./output.bend as O

def fields(merged: Nat, samples: Nat, p50: Maybe<&2,Nat>, p90: Maybe<&2,Nat>, p95: Maybe<&2,Nat>,
    p99: Maybe<&2,Nat>) -> List<&1,String & V.Json>:
  [("mergedCount",O.number(merged)),("sampleCount",O.number(samples)),("p50Ms",O.optional(Nat,O.number,p50)),
    ("p90Ms",O.optional(Nat,O.number,p90)),("p95Ms",O.optional(Nat,O.number,p95)),("p99Ms",O.optional(Nat,O.number,p99))]

def hour(value: T.Hour) -> V.Json:
  match value:
    case T.Hour{at,merged,samples,p50,p90,p95,p99}:
      J.obj(("hourMs",O.number(at)) <> fields(merged,samples,p50,p90,p95,p99))

def day(value: T.Daily) -> V.Json:
  match value:
    case T.Daily{at,merged,samples,p50,p90,p95,p99,hours}:
      J.obj(("dayMs",O.number(at)) <> ("hours",O.array(~T.Hour,~hour,hours)) <> fields(merged,samples,p50,p90,p95,p99))

def report(value: T.Report) -> V.Json:
  match value:
    case T.Rejected{}: V.JNull{}
    case T.Report{cutoffMs,partial,days}:
      J.obj([("cutoffMs",O.number(cutoffMs)),("partial",J.bool(partial)),("days",O.array(~T.Daily,~day,days))])
