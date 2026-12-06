import Base
import ../../readers/project.bend as P
import 0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend as Sha
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

import ./tool.bend as T
import ./results/project.bend as R
import ./source/usage.bend as U
import ./source/compaction.bend as C
import ./source/provider-usage.bend as N
import ./source/turn.bend as Turn
import ./source/merge-submission.bend as Merge

def codex_turn(kind: String, scope: String, session: String, turn: String, root: String,
    timestamp: String, started: String, completed: String, failed: Bool) -> String:
  Turn.receipt(kind,scope,session,turn,root,timestamp,started,completed,failed)

def merge_submission(event: String, kind: String, scope: String, session: String, owner: String, turn: String,
    item: String, client: String, clock: String, completed: String) -> String:
  Merge.submission(event,kind,scope,session,owner,turn,item,client,clock,completed)

def wrapped_shell_input(command: List<&2,String>, +exact: String, wrapper: String) -> String:
  +projected = T.shell_input(command,exact)
  Bool.pick(String,Bool.and(Bool.not(String.is_empty(exact)),String.eq(projected,exact)),wrapper,projected)

def clock_value(parsed: Maybe<&2,Nat>) -> Nat:
  match parsed:
    case Some{at}: at
    case None{}: 0n

def codex_kind(kind: String) -> String:
  match kind:
    case "function_call": "function_call"
    case "function_call_output": "function_call_output"
    case "custom_tool_call": "function_call"
    case "web_search_call": "function_call"
    case "custom_tool_call_output": "function_call_output"
    case _: ""

def dotted_parts(parts: List<&2,String>) -> Bool:
  match parts:
    case []: True{}
    case part <> rest: Bool.and(P.token(part),dotted_parts(rest))

def usage_identifier(+value: String) -> J.Val:
  +valid = Bool.and(Nat.is_le(String.length(value),128n),dotted_parts(String.split(value,'.')))
  Bool.pick(J.Val,Bool.and(Bool.not(String.is_empty(value)),valid),J.Str{J.utf8(value)},J.Null{})

def turn_field(kind: String, value: J.Val, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match kind value:
    case "function_call" J.Str{turn}: (J.utf8("turnId"),J.Str{turn}) <> fields
    case _ _: fields

def project_labels(private_wrapper: Bool, labels: String, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match private_wrapper:
    case True{}: fields
    case False{}: P.clock_field("toolInputRevision",2n) <> P.text_field("commandLabels",labels) <> fields

def pr_labels(has_pr: Bool, private_wrapper: Bool, labels: String, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match has_pr private_wrapper:
    case True{} False{}: P.text_field("commandLabels",labels) <> fields
    case _ _: project_labels(private_wrapper,labels,fields)

def label_fields(kind: String, +labels: String, details: T.ToolDetails, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match kind labels details:
    case "function_call" "" _: fields
    case "function_call" _ T.ToolDetails{+name,+nested,_,+shell,+stdin,_,+request,_,_,+prs}:
      +private_wrapper = Bool.or(String.starts_with(request,"ci-observer|"),String.eq(request,"command|dashboard/enablement/thread-trace-proof.sh"))
      +preview = T.pr_preview(prs,T.tool_input(name,nested,shell,stdin))
      +has_pr = Bool.and(Bool.not(String.is_empty(prs)),T.has_pr_preview(preview))
      pr_labels(has_pr,private_wrapper,labels,fields)
    case _ _ _: fields

def tool_receipt(wire_kind: String,+session: String,+call: String,clock: String, turn: String, +details: T.ToolDetails, labels: String) -> String:
  +kind = codex_kind(wire_kind)
  +at = clock_value(P.clock(clock))
  +key = String.concat([session,":",call,":",kind,":",Nat.show(at)])
  +valid = Bool.and(P.token(session),Bool.and(P.token(call),Nat.is_gt(at,0n)))
  +type_valid = Bool.or(String.eq(kind,"function_call"),String.eq(kind,"function_call_output"))
  fields : List<&1,Bytes.Bytes & J.Val> = [
    P.text_field("kind",kind),P.text_field("eventId",String.append("codex:",Sha.hex_of_text(key))),
    P.text_field("sessionId",session),P.text_field("callId",call),P.clock_field("timestampMs",at)]
  row : J.Val = J.Obj{T.tool_fields(kind,details,label_fields(kind,labels,details,turn_field(kind,usage_identifier(turn),fields)))}
  Bool.pick(String,Bool.and(valid,type_valid),P.render(row),"")

def usage_reasoning(value: String) -> J.Val:
  match value:
    case "true": J.Flag{True{}}
    case "false": J.Flag{False{}}
    case _: J.Null{}

def token_count(+session: String, clock: Maybe<&2,Nat>, provider: String, model: String, turn: String, forked_from: String,
    last: List<&2,U.UsageCounter>, cumulative: List<&2,U.UsageCounter>, reasoning: String) -> String:
  match clock:
    case None{}: ""
    case Some{+at}:
      +id = Sha.hex_of_text(String.concat([session,":",Nat.show(at)]))
      row : J.Val = J.Obj{[
        P.text_field("kind","token_count"),P.text_field("eventId",String.append("codex-usage:",id)),
        P.text_field("sessionId",session),P.clock_field("timestampMs",at),
        (J.utf8("provider"),usage_identifier(provider)),(J.utf8("model"),usage_identifier(model)),
        (J.utf8("turnId"),usage_identifier(turn)),(J.utf8("forkedFromSessionId"),usage_identifier(forked_from)),
        (J.utf8("last"),J.Obj{U.fields(last)}),(J.utf8("cumulative"),J.Obj{U.fields(cumulative)}),
        (J.utf8("lastIncludesReasoning"),usage_reasoning(reasoning))]}
      Bool.pick(String,P.token(session),P.render(row),"")

def codex_usage(session: String, clock: String, provider: String, model: String, turn: String, forked_from: String,
    last: List<&2,U.UsageCounter>, cumulative: List<&2,U.UsageCounter>, reasoning: String) -> String:
  token_count(session,P.clock(clock),provider,model,turn,forked_from,last,cumulative,reasoning)

def codex_compaction(session: String, receipts: List<&2,C.Observation>) -> String:
  C.compaction(session,receipts)

def codex_provider_usage(session: String, receipts: List<&2,C.Observation>) -> String:
  N.provider_usage(session,receipts)

def response_observation(+session: String, parsed: Maybe<&2,Nat>, +turn: String, value: J.Val) -> String:
  match parsed value:
    case Some{1n+offset} J.Str{identity}:
      +at = Nat.add(offset,1n)
      +key = String.concat([session,":",turn,":",Nat.show(at)])
      Bool.pick(String,P.token(session),P.render(J.Obj{[
        P.text_field("kind","assistant_response"),P.text_field("eventId",String.append("codex-response:",Sha.hex_of_text(key))),
        P.text_field("sessionId",session),P.clock_field("timestampMs",at),(J.utf8("turnId"),J.Str{identity})
      ]}),"")
    case _ _: ""

def codex(kind: String, session: String, call: String, clock: String, +turn: String, details: T.ToolDetails, labels: String) -> String:
  match kind:
    case "assistant_response": response_observation(session,P.clock(clock),turn,usage_identifier(turn))
    case _: tool_receipt(kind,session,call,clock,turn,details,labels)

def usage_retraction(+legacy_line: String, +parent: String, +child: String, clock: Maybe<&2,Nat>) -> String:
  match clock:
    case Some{at}:
      +digest = Sha.hex_of_text(legacy_line)
      +valid = Bool.and(Bool.not(String.is_empty(legacy_line)),
        Bool.and(P.token(parent),Bool.and(P.token(child),Bool.not(String.eq(parent,child)))))
      Bool.pick(String,valid,P.render(J.Obj{[
        P.text_field("kind","token_count_retraction"),P.text_field("eventId",String.append("codex-fork-retraction:",digest)),
        P.text_field("sessionId",parent),P.text_field("correctedSessionId",child),
        P.text_field("retractedSha256",digest),P.clock_field("timestampMs",at)]}),"")
    case None{}: ""

def codex_usage_retraction(legacy_line: String, parent: String, child: String, clock: String) -> String:
  usage_retraction(legacy_line,parent,child,P.clock(clock))


def codex_push_result(session: String, call: String, clock: String, offset: String, exit: String, lines: List<&2,R.ResultLine>) -> String:
  R.push_result(session,call,clock,offset,exit,lines)

def codex_fixture_result(session: String, call: String, clock: String, offset: String, exit: String, lines: List<&2,R.ResultLine>) -> String:
  R.fixture_result(session,call,clock,offset,exit,lines)
