import Base
import ../../../readers/project.bend as P
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha

type ResultLine is Data:
  ResultLine{block: U32, line: U32, scope: String, head: String, diagnostic: String, project: String}

def hex_chars(value: String) -> Bool:
  match value:
    case SNil{}: True{}
    case SCon{head,tail}:
      +c = Char.to_u32(head)
      +digit = Bool.and(U32.is_ge(c,48),U32.is_le(c,57))
      +lower = Bool.and(U32.is_ge(c,97),U32.is_le(c,102))
      Bool.and(Bool.or(digit,lower),hex_chars(tail))

def git_head(+value: String) -> Bool:
  Bool.and(Nat.is_eq(String.length(value),40n),hex_chars(value))

def marker(+scope: String, +head: String, diagnostic: String) -> List<&1,Bytes.Bytes & J.Val>:
  match diagnostic:
    case "closed_by_remote_host":
      [P.text_field("kind","ssh_closed_by_remote_host"),P.text_field("host","github.com")]
    case _:
      scopes : List<&2,String> = ["extract","transform","load","dashboard","public","platform","hooks"]
      Bool.pick(List<&1,Bytes.Bytes & J.Val>,
        Bool.and(List.contains(~String,~String.eq,scopes,scope),git_head(head)),
        [P.text_field("kind","verification_scope_start"),P.text_field("scope",scope),P.text_field("head",head)],[])

def append_marker(fields: List<&1,Bytes.Bytes & J.Val>, block: U32, line: U32, rest: List<&1,J.Val>) -> List<&1,J.Val>:
  match fields:
    case []: rest
    case head <> tail:
      J.Obj{P.clock_field("block",U32.to_nat(block)) <> P.clock_field("line",U32.to_nat(line)) <> head <> tail} <> rest

def fixture_marker(+project: String, +diagnostic: String) -> List<&1,Bytes.Bytes & J.Val>:
  +known = Bool.or(String.eq(diagnostic,"docker_address_pool_exhausted"),String.eq(diagnostic,"dashboard_fixture_cleanup_failed"))
  +scoped = Bool.and(String.starts_with(project,"plow-runtime-"),Bool.and(Nat.is_eq(String.length(project),19n),P.token(project)))
  Bool.pick(List<&1,Bytes.Bytes & J.Val>,Bool.and(known,scoped),
    [P.text_field("kind",diagnostic),P.text_field("project",project)],[])

def markers(lines: List<&2,ResultLine>, +fixture: Bool) -> List<&1,J.Val>:
  match lines:
    case []: []
    case ResultLine{block,line,scope,head,+diagnostic,project} <> rest:
      fields = Bool.pick(List<&1,Bytes.Bytes & J.Val>,fixture,fixture_marker(project,diagnostic),marker(scope,head,diagnostic))
      append_marker(fields,block,line,markers(rest,fixture))

def outcome(parsed: Maybe<&2,Nat>) -> J.Val:
  match parsed:
    case None{}: J.Null{}
    case Some{+code}:
      Bool.pick(J.Val,Nat.is_le(code,255n),
        J.Obj{[P.text_field("kind","exited"),P.clock_field("exitCode",code)]},J.Null{})

def timed(clock: Maybe<&2,Nat>, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match clock:
    case Some{at}: P.clock_field("timestampMs",at) <> fields
    case None{}: fields

def render_result(byte_offset: Maybe<&2,Nat>, items: List<&1,J.Val>, +session: String, +call: String, clock: String, exit: String, kind: String, +prefix: String) -> String:
  match byte_offset items:
    case Some{+byte} observations <> rest:
      +id = Sha.hex_of_text(String.concat([session,"/",call,"/",Nat.show(byte)]))
      fields : List<&1,Bytes.Bytes & J.Val> = [P.text_field("kind",kind),P.text_field("eventId",String.append(prefix,id)),
        P.text_field("sessionId",session),P.text_field("callId",call),P.clock_field("rolloutByteOffset",byte),
        (J.utf8("outcome"),outcome(Nat.read(exit))),(J.utf8("observations"),J.Arr{observations <> rest})]
      Bool.pick(String,Bool.and(P.token(session),P.token(call)),P.render(J.Obj{timed(P.clock(clock),fields)}),"")
    case _ _: ""


def push_result(session: String, call: String, clock: String, offset: String, exit: String, lines: List<&2,ResultLine>) -> String:
  render_result(Nat.read(offset),markers(lines,False{}),session,call,clock,exit,"codex_push_result","codex-push-result:")

def fixture_result(session: String, call: String, clock: String, offset: String, exit: String, lines: List<&2,ResultLine>) -> String:
  render_result(Nat.read(offset),markers(lines,True{}),session,call,clock,exit,"codex_fixture_result","codex-fixture-result:")
