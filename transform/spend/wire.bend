import Base
import ../runtime/json.bend as W

def fields(keys: List<&2,String>, values: List<&2,W.Value>) -> List<&2,W.Field>:
  match keys values:
    case key <> rest value <> more: W.Field{key,value} <> fields(rest,more)
    case _ _: []

def labels(hour: W.Value) -> W.Value:
  W.ObjectValue{[W.Field{"plow_source",W.StringValue{"codex_history"}},W.Field{"plow_hour",hour}]}

def envelope(values: List<&2,W.Value>) -> W.Value:
  match values:
    case [version,hour,timestamp,digest,record]:
      W.ObjectValue{[W.Field{"reference",W.ObjectValue{[W.Field{"version",version},W.Field{"labels",labels(hour)},
        W.Field{"timestampNs",timestamp},W.Field{"lineSha256",digest}]}},
        W.Field{"record",W.ObjectValue{fields(["kind","sessionId","eventId","timestampMs","callId","turnId","toolName","toolInput",
          "provider","model","lastIncludesReasoning","forkedFromSessionId","last","cumulative","githubRunLookup","spendCommands","nestedOperations",
          "retractedSha256","correctedSessionId","toolInputRevision","compactionResetMs","chargeMs","chargeSha256","priorUsageMs","priorUsageSha256","priorCumulative"],W.rows(record))}}]}
    case _: W.NullValue{}

def rows(items: List<&2,W.InputRow>) -> List<&2,W.InputRow>:
  match items:
    case []: []
    case W.InputRow{_,W.ArrayValue{values}} <> rest: W.InputRow{"",envelope(values)} <> rows(rest)
    case item <> rest: item <> rows(rest)
