import Base
import ../../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import ./usage.bend as U

type Observation is Data:
  Observation{kind: String, session: String, response: String, clock: String, ledger: String,
    model: String, provider: String, turn: String, counters: List<&2,U.UsageCounter>, wire: String, reasoning: String}

type CompactionProof is Data:
  CompactionProof{previousResponse: String, response: String, clock: String, nativeTotal: String, model: String, provider: String,
    turn: String, counters: List<&2,U.UsageCounter>, reasoning: String, resetClock: String, legacyTotal: String, resetWire: String}

def advances(before: Maybe<&2,Nat>, after: Maybe<&2,Nat>, count: Maybe<&2,Nat>) -> Bool:
  match before after count:
    case Some{+a} Some{+b} Some{1n+n}:
      Bool.and(Nat.is_gt(b,a),Nat.is_eq(Nat.sub(b,a),Nat.add(n,1n)))
    case _ _ _: False{}

def follows(before: String, after: String, counters: List<&2,U.UsageCounter>) -> Bool:
  advances(Nat.read(before),Nat.read(after),Nat.read(U.value(counters,"total_tokens")))

def ordered(rows: List<&2,Maybe<&2,Nat>>, +previous: Nat) -> Bool:
  match rows:
    case []: True{}
    case Some{1n+n} <> rest:
      +at = Nat.add(n,1n)
      Bool.and(Nat.is_le(previous,at),ordered(rest,at))
    case _: False{}

def marker(+counters: List<&2,U.UsageCounter>) -> Bool:
  Bool.and(String.eq(U.value(counters,"input_tokens"),"0"),
    Bool.and(String.eq(U.value(counters,"output_tokens"),"0"),
      Bool.and(String.eq(U.value(counters,"cached_input_tokens"),"0"),
        String.eq(U.value(counters,"reasoning_output_tokens"),"0"))))

def session_matches(+session: String, sessions: List<&2,String>) -> Bool:
  match sessions:
    case []: True{}
    case value <> rest: Bool.and(String.eq(session,value),session_matches(session,rest))

def model_parts(parts: List<&2,String>) -> Bool:
  match parts:
    case []: True{}
    case value <> rest: Bool.and(P.token(value),model_parts(rest))

def emit(+session: String, response: String, clock: Maybe<&2,Nat>, reset: Maybe<&2,Nat>,
    model: String, provider: String, turn: String, counters: List<&2,U.UsageCounter>, wire: String,
    +reasoning: String) -> String:
  match clock reset:
    case Some{at} Some{reset_at}:
      reasoning_flag = Bool.pick(J.Val,String.eq(reasoning,"true"),J.Flag{True{}},
        Bool.pick(J.Val,String.eq(reasoning,"false"),J.Flag{False{}},J.Null{}))
      P.render(J.Obj{[
        P.text_field("kind","token_count_compaction"),
        P.text_field("eventId",String.append("codex-compaction:",Sha.hex_of_text(String.concat([session,":",response])))),
        P.text_field("sessionId",session),P.clock_field("timestampMs",at),
        P.text_field("provider",provider),P.text_field("model",model),P.text_field("turnId",turn),
        P.clock_field("compactionResetMs",reset_at),P.text_field("retractedSha256",Sha.hex_of_text(wire)),
        (J.utf8("last"),J.Obj{U.fields(counters)}),(J.utf8("lastIncludesReasoning"),reasoning_flag)]})
    case _ _: ""

# Both ledgers account for the ordinary requests surrounding the checkpoint.
# The native ledger alone advances by the compaction request in between.
def verify(+session: String, receipts: List<&2,Observation>) -> Maybe<&2,CompactionProof>:
  match receipts:
    case [Observation{"native",before_session,before_response,before_clock,before_total,_,_,_,before_usage,_,_},
          Observation{"legacy",old_session,_,old_clock,+old_total,_,_,_,old_usage,_,_},
          Observation{"native",comp_session,+response,+clock,+total,+model,+provider,turn,+counters,_,reasoning},
          Observation{"checkpoint",embedded_session,embedded_response,checkpoint_clock,embedded_total,_,_,_,embedded,_,_},
          Observation{"legacy",reset_session,_,+reset,+reset_total,_,_,_,reset_usage,+wire,_},
          Observation{"native",next_session,+next_response,next_clock,next_total,next_model,next_provider,_,+next_usage,_,_},
          Observation{"legacy",final_session,_,final_clock,final_total,_,_,_,final_usage,_,_}]:
      +same_owner = session_matches(session,
        [before_session,old_session,comp_session,embedded_session,reset_session,next_session,final_session])
      +identity = Bool.and(P.token(session),Bool.and(P.token(response),Bool.and(String.eq(response,embedded_response),
        Bool.and(P.token(next_response),Bool.not(String.eq(response,next_response))))))
      +context = Bool.and(model_parts(String.split(model,'.')),Bool.and(P.token(provider),
        Bool.and(String.eq(model,next_model),String.eq(provider,next_provider))))
      +clocks = ordered([P.clock(before_clock),P.clock(old_clock),P.clock(clock),P.clock(checkpoint_clock),
        P.clock(reset),P.clock(next_clock),P.clock(final_clock)],0n)
      +native = Bool.and(String.eq(total,embedded_total),
        Bool.and(U.same(counters,embedded),Bool.and(follows(before_total,total,counters),follows(total,next_total,next_usage))))
      +legacy = Bool.and(String.eq(old_total,reset_total),Bool.and(Bool.not(String.is_empty(wire)),
        Bool.and(marker(reset_usage),Bool.and(U.same(before_usage,old_usage),
          Bool.and(U.same(next_usage,final_usage),follows(reset_total,final_total,next_usage))))))
      +valid = Bool.and(same_owner,Bool.and(identity,Bool.and(context,Bool.and(clocks,Bool.and(native,legacy)))))
      Bool.pick(Maybe<&2,CompactionProof>,valid,
        Some{CompactionProof{before_response,response,clock,total,model,provider,turn,counters,reasoning,reset,reset_total,wire}},None{})
    case _: None{}

def publish(session: String, proof: Maybe<&2,CompactionProof>) -> String:
  match proof:
    case Some{CompactionProof{_,response,clock,_,model,provider,turn,counters,reasoning,reset,_,wire}}:
      emit(session,response,P.clock(clock),P.clock(reset),model,provider,turn,counters,wire,reasoning)
    case None{}: ""

def compaction(+session: String, receipts: List<&2,Observation>) -> String:
  publish(session,verify(session,receipts))
