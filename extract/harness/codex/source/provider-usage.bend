import Base
import ../../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import ./usage.bend as U
import ./compaction.bend as C

def previous_total(receipts: List<&2,C.Observation>, +session: String, +event: String, +clock: Nat) -> Maybe<&2,Nat>:
  match receipts:
    case []: Some{0n}
    case C.Observation{"native",owner,+prior,at,ledger,_,_,_,_,_,_} <> _:
      Bool.pick(Maybe<&2,Nat>,Bool.and(String.eq(owner,session),Bool.and(P.token(prior),
        Bool.and(Bool.not(String.eq(prior,event)),C.ordered([P.clock(at),Some{clock}],0n)))),P.clock(ledger),None{})
    case _ <> rest: previous_total(rest,session,event,clock)

def emit(valid: Bool, +session: String, response: String, at: Nat, charge: Nat, wire: String) -> String:
  match valid:
    case False{}: ""
    case True{}:
      P.render(J.Obj{[
        P.text_field("kind","token_count_provider"),
        P.text_field("eventId",String.append("codex-provider:",Sha.hex_of_text(String.concat([session,":",response])))),
        P.text_field("sessionId",session),P.clock_field("timestampMs",at),P.clock_field("chargeMs",charge),
        P.text_field("chargeSha256",Sha.hex_of_text(wire))]})

def matched(+session: String, +response: String, pair: Maybe<&2,Nat> & Maybe<&2,Nat>, +ledger: String,
    counters: List<&2,U.UsageCounter>, wire: String, rest: List<&2,C.Observation>) -> String:
  match pair:
    case (Some{+at},Some{+charge}):
      +advances = C.advances(previous_total(rest,session,response,at),Nat.read(ledger),Nat.read(U.value(counters,"total_tokens")))
      emit(Bool.and(Nat.is_le(at,charge),advances),session,response,at,charge,wire)
    case _: ""

# An ordinary native receipt is a witness for an existing charge. Both ledgers
# must agree, and the witness does not supply independent tokens or a price.
def provider_usage(+session: String, receipts: List<&2,C.Observation>) -> String:
  match receipts:
    case C.Observation{"legacy",left,_,charge,legacy,+model,+provider,turn,last,wire,+legacy_reasoning} <>
        C.Observation{"native",right,+response,clock,+ledger,native_model,native_provider,native_turn,+counters,_,+native_reasoning} <> rest:
      +identity = Bool.and(P.token(response),Bool.and(P.token(session),C.session_matches(session,[left,right])))
      +context = Bool.and(P.token(provider),Bool.and(C.model_parts(String.split(model,'.')),
        Bool.and(String.eq(provider,native_provider),Bool.and(String.eq(model,native_model),String.eq(turn,native_turn)))))
      +totals = Bool.and(String.eq(legacy,ledger),Bool.and(U.same(last,counters),
        Bool.or(String.is_empty(native_reasoning),Bool.or(String.is_empty(legacy_reasoning),String.eq(native_reasoning,legacy_reasoning)))))
      Bool.pick(String,Bool.and(identity,Bool.and(context,totals)),matched(session,response,(P.clock(clock),P.clock(charge)),ledger,counters,wire,rest),"")
    case _: ""
