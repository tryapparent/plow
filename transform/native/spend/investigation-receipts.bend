import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../output.bend as O
import ../../spend/ci-retries.bend as CI
import ../../spend/retries/retry-investigation.bend as Investigation

def optional_text(+value: String) -> V.Json:
  Bool.pick(V.Json,String.is_empty(value),V.JNull{},J.str(value))

def cells(rows: List<&2,Investigation.Receipt>) -> V.Json:
  match rows:
    case []: V.JNil{}
    case Investigation.Receipt{session,event,_,Investigation.Link{repo,workflow,run,head,_,
        Investigation.Witness{at,CI.Receipt{first,failed,first_event},CI.Receipt{last,recovered,last_event},attempt}}} <> rest:
      receipt = J.obj([("sessionId",J.str(session)),("eventId",J.str(event)),
        ("repository",J.str(repo)),("workflowId",J.str(workflow)),("runId",J.str(run)),("headSha",J.str(head)),
        ("actionTimestampMs",O.number(at)),("failedAtMs",O.number(failed)),("recoveredAtMs",O.number(recovered)),
        ("failedAttempt",O.number(first)),("failedReceipt",optional_text(first_event)),
        ("recoveredAttempt",O.number(last)),("recoveredReceipt",optional_text(last_event)),
        ("requestedAttempt",optional_text(attempt))])
      V.JCons{receipt,cells(rest)}
    case _ <> rest: cells(rest)

def evidence(rows: List<&2,Investigation.Receipt>) -> V.Json:
  V.JArr{cells(rows)}
