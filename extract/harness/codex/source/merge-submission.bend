import Base
import ../../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J

def hex(token: String) -> Bool:
  match token:
    case SNil{}: True{}
    case SCon{head,tail}:
      +code = Char.to_u32(head)
      +digit = Bool.and(U32.is_ge(code,48),U32.is_le(code,57))
      +letter = Bool.and(U32.is_ge(code,97),U32.is_le(code,102))
      Bool.and(Bool.or(digit,letter),hex(tail))

def valid_batch(+batch: String) -> Bool:
  Bool.and(Nat.is_eq(String.length(batch),64n),hex(batch))

def record(+scope: String, +session: String, +turn: String, +item: String, +batch: String,
    timestamp: Maybe<&2,Nat>, submitted: Maybe<&2,Nat>) -> String:
  match timestamp submitted:
    case Some{+observed} Some{+at}:
      +identity = Bool.and(P.token(scope),Bool.and(P.token(session),Bool.and(P.token(turn),P.token(item))))
      +valid = Bool.and(identity,Bool.and(valid_batch(batch),Nat.is_le(at,observed)))
      +thread = String.concat(["codex:",scope,":",session])
      +event = String.append("codex-merge:",Sha.hex_of_text(String.concat([thread,"/",turn,"/",item])))
      row : J.Val = J.Obj{[
        P.text_field("kind","codex_merge_submission"),P.text_field("eventId",event),P.text_field("scope",scope),
        P.text_field("threadKey",thread),P.text_field("sessionId",session),P.text_field("turnId",turn),
        P.text_field("itemId",item),P.text_field("batchId",batch),P.clock_field("timestampMs",observed),
        P.clock_field("submittedMs",at)]}
      Bool.pick(String,valid,P.render(row),"")
    case _ _: ""

def decoded(event: String, kind: String, +scope: String, +session: String, owner: String, +turn: String,
    +item: String, parts: List<&2,String>, clock: String, completed: String) -> String:
  match event kind parts:
    case "item_completed" "UserMessage" "plow-merge" <> batch <> []:
      Bool.pick(String,String.eq(session,owner),record(scope,session,turn,item,batch,P.clock(clock),P.clock(completed)),"")
    case _ _ _: ""

def submission(event: String, kind: String, scope: String, session: String, owner: String, turn: String,
    item: String, client: String, clock: String, completed: String) -> String:
  decoded(event,kind,scope,session,owner,turn,item,String.split(client,':'),clock,completed)
