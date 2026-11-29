import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../overview/pr-cycle-time.bend as T
import ./output.bend as O

def day(value: T.Day) -> V.Json:
  match value:
    case T.Day{dayMs,mergedCount,p50Ms,p90Ms,p95Ms}:
      J.obj([("dayMs",O.number(dayMs)),("mergedCount",O.number(mergedCount)),
        ("p50Ms",O.optional(Nat,O.number,p50Ms)),("p90Ms",O.optional(Nat,O.number,p90Ms)),
        ("p95Ms",O.optional(Nat,O.number,p95Ms))])

def report(value: T.Report) -> V.Json:
  match value:
    case T.Rejected{}: V.JNull{}
    case T.Report{cutoffMs,partial,days}:
      J.obj([("cutoffMs",O.number(cutoffMs)),("partial",J.bool(partial)),("days",O.array(~T.Day,~day,days))])
