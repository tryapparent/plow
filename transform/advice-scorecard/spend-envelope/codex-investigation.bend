import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/output.bend as Out
import ../session-cohort/main.bend as C
import ../score.bend as S
import ../trial-input.bend as Dec
import ./main.bend as Spend

def clock_parts(prefix: Maybe<&2,Nat>, suffix: Maybe<&2,Nat>) -> Bool:
  match prefix suffix:
    case Some{a} Some{b}: Bool.or(Nat.is_gt(a,0n),Nat.is_gt(b,0n))
    case _ _: False{}

def decimal_clock(split: Bool, +value: String) -> Bool:
  match split:
    case True{}: clock_parts(Nat.read(String.take(value,10n)),Nat.read(String.drop(value,10n)))
    case False{}: Nat.is_gt(Dec.zero(Nat.read(value)),0n)

def clock_present(+value: String) -> Bool:
  +size = String.length(value)
  S.all([Nat.is_ge(size,7n),Nat.is_le(size,19n),decimal_clock(Nat.is_gt(size,10n),value)])

def receipt(clock: String, hash: String, source: String) -> Bool:
  S.all([clock_present(clock),Nat.is_eq(String.length(hash),64n),String.eq(source,"codex_history")])

def exact_evidence(+doc: W.Value, session: String, invocation: String, event: String, at: Nat) -> String:
  +digest = W.field(doc,"action_line_sha256")
  +usage = receipt(W.field(doc,"source_timestamp_ns"),W.field(doc,"source_line_sha256"),W.field(doc,"usage_source"))
  +action = receipt(W.field(doc,"action_timestamp_ns"),digest,W.field(doc,"action_source"))
  +classified = Bool.and(String.eq(W.field(doc,"activity"),"Investigate"),String.eq(W.field(doc,"activity_status"),"classified"))
  +valid = S.all([usage,action,classified,W.named(session),W.named(invocation),W.named(event),
    Nat.is_gt(at,0n),Spend.has_amount(W.clock(doc,"estimated_usd_nano"))])
  Bool.pick(String,valid,digest,"")

def actions(rows: List<&2,W.Value>) -> List<&2,C.Action>:
  match rows:
    case []: []
    case +doc <> rest:
      +session = W.field(doc,"codex_session_id")
      +event = W.field(doc,"event_id")
      +invocation = W.field(doc,"invocation_id")
      +at = Dec.nat(doc,"timestamp_ms")
      +id = String.append("codex:",W.key(session,invocation))
      C.Action{session,"",id,exact_evidence(doc,session,invocation,event,at),at,at,
        Dec.nat(doc,"estimated_usd_nano"),session,event,doc} <> actions(rest)

def fields(expected: Spend.Revision, +publication: W.Value, rows: W.Value) -> C.Snapshot:
  match rows:
    case W.ArrayValue{items}:
      +partial = Bool.or(Spend.partial(W.at(publication,"partial")),Bool.not(Spend.matches(Spend.revisions(publication),expected)))
      C.Snapshot{Dec.nat(publication,"window_start_ms"),Dec.nat(publication,"cutoff_ms"),partial,actions(items)}
    case _: C.Snapshot{0n,0n,True{},[]}

def snapshot(expected: Spend.Revision, +doc: W.Value) -> C.Snapshot:
  fields(expected,W.at(doc,"publication"),W.at(doc,"actions"))

def report(item: C.Action) -> V.Json:
  match item:
    case C.Action{+session,_,id,_,at,_,cost,_,event,+source}:
      J.obj([("sessionKey",J.str(session)),("codexSessionId",J.str(session)),("source",J.str("codex_history")),
        ("invocationId",J.str(W.field(source,"invocation_id"))),("actionSpanId",J.str(id)),
        ("eventId",J.str(event)),("timestampMs",Out.number(at)),("estimatedUsdNano",Out.number(cost)),
        ("sourceLineSha256",J.str(W.field(source,"source_line_sha256"))),
        ("sourceTimestampNs",J.str(W.field(source,"source_timestamp_ns"))),
        ("actionLineSha256",J.str(W.field(source,"action_line_sha256"))),
        ("actionTimestampNs",J.str(W.field(source,"action_timestamp_ns")))])
