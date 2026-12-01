import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ./ranking-output.bend as Evidence
import ../spend/pricing.bend as P
import ../spend/reconcile.bend as R
import ../spend/report.bend as S

def estimate(value: P.Estimate) -> List<&1,String & V.Json>:
  match value:
    case P.Estimated{amount}: [("status",J.str("estimated")),("estimatedUsdNano",O.number(amount))]
    case P.Unpriced{reason}: [("status",J.str(reason)),("estimatedUsdNano",V.JNull{})]

def decision(value: R.Decision) -> List<&1,String & V.Json>:
  match value:
    case R.Count{priced,gap}: ("usageGap",J.bool(gap)) <> estimate(priced)
    case R.Repeated{}: [("status",J.str("repeated")),("estimatedUsdNano",V.JNull{})]
    case R.Uncertain{reason}: [("status",J.str(reason)),("estimatedUsdNano",V.JNull{})]

def sample(value: S.Sample) -> V.Json:
  match value:
    case S.Sample{session,at,event,ref,result}:
      J.obj(("sessionId",J.str(session)) <> ("timestampMs",O.number(at)) <> ("eventId",J.str(event)) <>
        ("reference",Evidence.reference(ref)) <> decision(result))

def report(value: S.Report) -> V.Json:
  match value:
    case S.Report{from,cutoff,partial,unknown,samples}:
      J.obj([("windowStartMs",O.number(from)),("cutoffMs",O.number(cutoff)),("pricingRevision",J.str(P.revision())),
        ("partial",J.bool(partial)),("unresolvedReceipts",O.number(unknown)),("samples",O.array(~S.Sample,~sample,samples))])
