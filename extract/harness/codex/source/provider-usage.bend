import Base
import ../../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes
import ./usage.bend as U
import ./compaction.bend as C

type Baseline is Data:
  Baseline{legacy: String, native: String, clock: String, digest: String}

def retain(name: String, value: J.Val, rest: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match name:
    case "eventId": rest
    case "timestampMs": rest
    case name: (J.utf8(name),value) <> rest

def stable_fields(fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match fields:
    case []: []
    case (key,value) <> rest: retain(Bytes.to_string(key),value,stable_fields(rest))

def stable_usage(parsed: Maybe<&1,J.Val>) -> String:
  match parsed:
    case Some{J.Obj{fields}}: P.render(J.Obj{stable_fields(fields)})
    case _: ""

def same_usage(+later: String, earlier: String) -> Bool:
  +claim = stable_usage(J.parse.strict.bytes(J.utf8(earlier),16))
  Bool.and(Bool.not(String.is_empty(claim)),String.eq(claim,stable_usage(J.parse.strict.bytes(J.utf8(later),16))))

def replay_of(later: C.Observation, earlier: C.Observation, before: Nat) -> Bool:
  match later earlier:
    case C.Observation{"legacy",left,_,later_clock,later_total,_,_,_,_,later_wire,_}
         C.Observation{"legacy",right,_,earlier_clock,earlier_total,_,_,_,_,earlier_wire,_}:
      +same_ledger = Bool.and(String.eq(left,right),String.eq(later_total,earlier_total))
      +ordered = C.ordered([P.clock(earlier_clock),P.clock(later_clock),Some{before}],0n)
      Bool.and(same_ledger,Bool.and(ordered,same_usage(later_wire,earlier_wire)))
    case _ _: False{}

def previous(receipts: List<&2,C.Observation>, +session: String, +event: String, +clock: Nat) -> Maybe<&2,Baseline>:
  match receipts:
    case []: Some{Baseline{"0","0","",""}}
    case C.Observation{"legacy",left,_,+old_clock,legacy,_,_,_,last,wire,_} <>
        C.Observation{"native",right,+prior,prior_clock,native,_,_,_,counters,_,_} <> _:
      +identity = Bool.and(C.session_matches(session,[left,right]),Bool.and(P.token(prior),Bool.not(String.eq(prior,event))))
      +ordered = C.ordered([P.clock(prior_clock),P.clock(old_clock),Some{clock}],0n)
      Bool.pick(Maybe<&2,Baseline>,Bool.and(identity,Bool.and(ordered,U.same(last,counters))),
        Some{Baseline{legacy,native,old_clock,Sha.hex_of_text(wire)}},None{})
    case later <> +earlier <> rest:
      Bool.pick(Maybe<&2,Baseline>,replay_of(later,earlier,clock),previous(earlier <> rest,session,event,clock),None{})
    case _: None{}

def after_compaction(proof: Maybe<&2,C.CompactionProof>, response: String) -> Maybe<&2,Baseline>:
  match proof:
    case Some{C.CompactionProof{+previous,_,_,native,_,_,_,_,_,reset,legacy,wire}}:
      +distinct = Bool.and(P.token(previous),Bool.not(String.eq(previous,response)))
      Bool.pick(Maybe<&2,Baseline>,distinct,Some{Baseline{legacy,native,reset,Sha.hex_of_text(wire)}},None{})
    case None{}: None{}

def baseline(prior: Maybe<&2,Baseline>, receipts: List<&2,C.Observation>,
    session: String, response: String) -> Maybe<&2,Baseline>:
  match prior:
    case Some{pair}: Some{pair}
    case None{}: after_compaction(C.verify(session,List.reverse(&2,C.Observation,receipts)),response)

def advances(baseline: Maybe<&2,Baseline>, legacy: String, native: String,
    +counters: List<&2,U.UsageCounter>) -> Bool:
  match baseline:
    case Some{Baseline{old_legacy,old_native,_,_}}:
      Bool.and(C.follows(old_legacy,legacy,counters),C.follows(old_native,native,counters))
    case None{}: False{}

def anchor(clock: Maybe<&2,Nat>, total: Maybe<&2,Nat>, digest: String) -> List<&1,Bytes.Bytes & J.Val>:
  match clock total:
    case Some{at} Some{count}:
      [P.clock_field("priorUsageMs",at),P.clock_field("priorCumulative",count),P.text_field("priorUsageSha256",digest)]
    case _ _: []

def emit(valid: Bool, +session: String, response: String, at: Nat, charge: Nat, wire: String,
    baseline: Maybe<&2,Baseline>) -> String:
  match valid baseline:
    case True{} Some{Baseline{legacy,_,clock,digest}}:
      P.render(J.Obj{
        P.text_field("kind","token_count_provider") <>
        P.text_field("eventId",String.append("codex-provider:",Sha.hex_of_text(String.concat([session,":",response])))) <>
        P.text_field("sessionId",session) <> P.clock_field("timestampMs",at) <> P.clock_field("chargeMs",charge) <>
        P.text_field("chargeSha256",Sha.hex_of_text(wire)) <> anchor(P.clock(clock),P.clock(legacy),digest)})
    case _ _: ""

def matched(+session: String, +response: String, pair: Maybe<&2,Nat> & Maybe<&2,Nat>, legacy: String, native: String,
    counters: List<&2,U.UsageCounter>, wire: String, rest: List<&2,C.Observation>, receipts: List<&2,C.Observation>) -> String:
  match pair:
    case (Some{+at},Some{+charge}):
      +prior = baseline(previous(rest,session,response,at),receipts,session,response)
      +advanced = advances(prior,legacy,native,counters)
      emit(Bool.and(Nat.is_le(at,charge),advanced),session,response,at,charge,wire,prior)
    case _: ""

# An ordinary native receipt is a witness for an existing charge. Both ledgers
# must advance by the same request, without requiring the same historical total.
def provider_usage(+session: String, +receipts: List<&2,C.Observation>) -> String:
  match receipts:
    case C.Observation{"legacy",left,_,charge,legacy,+model,+provider,turn,last,wire,+legacy_reasoning} <>
        C.Observation{"native",right,+response,clock,ledger,native_model,native_provider,native_turn,+counters,_,+native_reasoning} <> rest:
      +identity = Bool.and(P.token(response),Bool.and(P.token(session),C.session_matches(session,[left,right])))
      +context = Bool.and(P.token(provider),Bool.and(C.model_parts(String.split(model,'.')),
        Bool.and(String.eq(provider,native_provider),Bool.and(String.eq(model,native_model),String.eq(turn,native_turn)))))
      +totals = Bool.and(U.same(last,counters),
        Bool.or(String.is_empty(native_reasoning),Bool.or(String.is_empty(legacy_reasoning),String.eq(native_reasoning,legacy_reasoning))))
      Bool.pick(String,Bool.and(identity,Bool.and(context,totals)),
        matched(session,response,(P.clock(clock),P.clock(charge)),legacy,ledger,counters,wire,rest,receipts),"")
    case _: ""
