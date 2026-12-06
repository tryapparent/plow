import Base
import ../../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J

def repository_chars(text: String) -> Bool:
  match text:
    case SNil{}: True{}
    case SCon{+head,tail}:
      +code = Char.to_u32(head)
      +allowed = Bool.or(U32.is_eq(code,46),P.token_chars(SCon{head,SNil{}}))
      Bool.and(Bool.and(allowed,Bool.not(U32.is_eq(code,58))),repository_chars(tail))

def repository_part(+value: String) -> Bool:
  +valid = Bool.and(Bool.not(String.is_empty(value)),Nat.is_le(String.length(value),100n))
  Bool.and(valid,Bool.and(Bool.not(String.eq(value,".")),Bool.and(Bool.not(String.eq(value,"..")),repository_chars(value))))

def repository(parts: List<&2,String>) -> Bool:
  match parts:
    case owner <> name <> []: Bool.and(repository_part(owner),repository_part(name))
    case _: False{}

def render(+scope: String, +session: String, +call: String, requested: String, +repo: String, url: String,
    number: Maybe<&2,Nat>, created: Maybe<&2,Nat>, observed: Maybe<&2,Nat>) -> String:
  match number created observed:
    case Some{pr} Some{+at} Some{+seen}:
      +identities = Bool.and(P.token(scope),Bool.and(P.token(session),P.token(call)))
      +number_text = Nat.show(pr)
      +expected_url = String.concat(["https://github.com/",repo,"/pull/",number_text])
      +target = Bool.and(repository(String.split(repo,'/')),
        Bool.and(String.eq(repo,requested),String.eq(expected_url,url)))
      +thread = String.concat(["codex:",scope,":",session])
      +key = String.concat([thread,"/",call,"/",repo,"/",number_text])
      row : J.Val = J.Obj{[
        P.text_field("kind","codex_pr_link"),P.text_field("eventId",String.append("codex-pr:",Sha.hex_of_text(key))),
        P.text_field("threadId",thread),P.text_field("sessionId",session),P.text_field("callId",call),
        P.text_field("repository",repo),P.text_field("prNumber",number_text),P.text_field("linkSource","created"),
        P.clock_field("timestampMs",at),P.clock_field("observedMs",seen)]}
      Bool.pick(String,Bool.and(identities,Bool.and(target,Nat.is_le(at,seen))),P.render(row),"")
    case _ _ _: ""

def receipt(scope: String, session: String, call: String, requested: String, repo: String, url: String,
    number: String, created: String, observed: String) -> String:
  render(scope,session,call,String.to_lower(requested),String.to_lower(repo),String.to_lower(url),
    P.clock(number),P.clock(created),P.clock(observed))
