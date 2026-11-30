import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../overview/pr-cycle-time.bend as T
import ./output.bend as O

def percentiles(p50: Maybe<&2,Nat>, p90: Maybe<&2,Nat>, p95: Maybe<&2,Nat>) -> List<&1,String & V.Json>:
  [("p50Ms",O.optional(Nat,O.number,p50)),("p90Ms",O.optional(Nat,O.number,p90)),("p95Ms",O.optional(Nat,O.number,p95))]

def hour(value: T.Hour) -> V.Json:
  match value:
    case T.Hour{hourMs,count,p50,p90,p95}:
      J.obj(("hourMs",O.number(hourMs)) <> ("mergedCount",O.number(count)) <> percentiles(p50,p90,p95))

def day(value: T.Daily) -> V.Json:
  match value:
    case T.Daily{dayMs,count,p50,p90,p95,hours}:
      J.obj(("dayMs",O.number(dayMs)) <> ("mergedCount",O.number(count)) <>
        ("hours",O.array(~T.Hour,~hour,hours)) <> percentiles(p50,p90,p95))

def report(value: T.Report) -> V.Json:
  match value:
    case T.Rejected{}: V.JNull{}
    case T.Report{cutoffMs,partial,days}:
      J.obj([("cutoffMs",O.number(cutoffMs)),("partial",J.bool(partial)),("days",O.array(~T.Daily,~day,days))])
