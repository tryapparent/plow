import Base
import ./json.bend as W
import ./classify.bend as C

import ./event.bend as E
import ./harness/codex.bend as Codex
import ./harness/claude-code.bend as Claude
import ./harness/pi.bend as Pi
import ./harness/antigravity.bend as Antigravity

def clock_kind(tool: String) -> String:
  match tool:
    case "functions.exec": "tool_envelope"
    case "": ""
    case _: "invocation"

def normalized_event(+row: W.Value, +kind: String, session: String, thread: String, anchor: Maybe<&2, Nat>,
    start: Maybe<&2, Nat>, end: Maybe<&2, Nat>) -> E.Row:
  +tool = W.field(row, "tool")
  +category = C.receipt_category(tool, W.rows(W.at(row, "commandActions")))
  +reported = Bool.pick(Maybe<&2, Nat>, String.eq(kind, "end"), W.clock(row, "durationMs"), None{})
  E.make(W.field(row, "source"), session, W.field(row, "invocationId"), thread, W.field(row, "eventId"), kind,
    None{}, anchor, start, end, reported, clock_kind(tool), category, C.syntax(W.at(row, "syntax")), E.ToolDetail{"", "", "", 0n, "", "", "", "", E.no_stages()})

def normalized_claim(+row: W.Value, kind: String, +ending: Bool, +clock: Maybe<&2, Nat>) -> E.Row:
  normalized_event(row, kind, W.field(row, "sessionId"), W.field(row, "threadId"),
    W.fallback(clock, W.clock(row, "observedMs")), Bool.pick(Maybe<&2, Nat>, ending, None{}, clock),
    Bool.pick(Maybe<&2, Nat>, ending, clock, None{}))

def normalized_kind(kind: String, +row: W.Value) -> E.Row:
  match kind:
    case "activity":
      +clock = W.clock(row, "atMs")
      E.activity(W.field(row, "sessionId"), W.field(row, "threadId"), clock, clock)
    case "start": normalized_claim(row, "start", False{}, W.clock(row, "atMs"))
    case "end": normalized_claim(row, "end", True{}, W.clock(row, "atMs"))
    case _: E.Invalid{}

def normalized(+row: W.Value) -> E.Row:
  normalized_kind(W.field(row, "kind"), row)

def t3_run(+row: W.Value) -> E.Row:
  +run = W.at(row, "run")
  +thread = W.field(run, "threadId")
  +requested = W.clock(run, "requestedMs")
  +started = W.clock(run, "startedMs")
  +completed = W.clock(run, "completedMs")
  E.activity(W.field(run, "sessionId"), thread, W.fallback(requested, started), W.fallback(completed, started))

def provider_receipt(+row: W.Value, +syntax: W.Value, +ref: E.Reference, +kind: String) -> E.Row:
  match ref:
    case E.Reference{_, _, _, _, +digest}:
      +item = W.at(row, "item")
      +thread = W.field(row, "threadId")
      +turn = W.field(row, "turnId")
      +start = W.clock(item, "startedAtMs")
      +end = Bool.pick(Maybe<&2, Nat>, String.eq(kind, "end"), W.clock(item, "completedAtMs"), None{})
      +clock = Bool.pick(Maybe<&2, Nat>, String.eq(kind, "end"), end, start)
      +anchor = W.fallback(clock, W.fallback(W.clock(row, "observedMs"), W.clock(row, "timestampMs")))
      +valid = Bool.and(String.eq(W.field(item, "type"), "commandExecution"), Bool.and(W.named(thread), W.named(turn)))
      Bool.pick(E.Row, valid, E.make("t3_file_actions", W.key(thread, turn), W.field(item, "id"), thread, digest, kind,
        Some{ref}, anchor, start, end, None{}, "invocation",
        C.receipt_category("", W.rows(W.at(item, "commandActions"))), C.syntax(syntax), E.ToolDetail{"", "", "", 0n, "", "", "", "", E.no_stages()}), E.Invalid{})

def step_number(number: Maybe<&2,Nat>) -> String:
  match number:
    case Some{value}: Nat.show(value)
    case None{}: ""

def github_step(+row: W.Value, ref: E.Reference) -> E.Row:
  +repo = W.field(row,"repository")
  +run = W.field(row,"runId")
  +attempt = W.field(row,"attempt")
  +sha = W.field(row,"headSha")
  +job = W.field(row,"jobId")
  +number = W.clock(row,"stepNumber")
  +id = W.field(row,"eventId")
  +start = W.clock(row,"startedMs")
  +end = W.clock(row,"completedMs")
  +session = String.concat([W.key_part(repo),W.key_part(run),W.key_part(attempt),sha])
  E.make("github_history",session,W.key(job,step_number(number)),"",id,"step",Some{ref},
    W.fallback(W.clock(row,"timestampMs"),W.clock(row,"observedMs")),start,end,None{},"ci_step",
    C.ci_category(repo,W.field(row,"program"),W.field(row,"action")),C.Syntax{"",[]}, E.ToolDetail{"", "", "", 0n, "", "", "", "", E.no_stages()})

def native_kind(source: String, kind: String, method: String, +row: W.Value, +syntax: W.Value, +ref: E.Reference) -> E.Row:
  match source kind method:
    case "codex_history" +native _: Codex.decode(native, row, ref, syntax)
    case "claude_code_history" +native _: Claude.decode(native, row, ref)
    case "pi_history" +native _: Pi.decode(native, row, ref)
    case "antigravity_history" +native _: Antigravity.decode(native, row, ref)
    case "t3" "t3_run" _: t3_run(row)
    case "t3_history" "t3_activity_run" _: t3_run(row)
    case "t3_file_actions" "t3_file_actions" "item/started": provider_receipt(row, syntax, ref, "start")
    case "t3_file_actions" "t3_file_actions" "item/completed": provider_receipt(row, syntax, ref, "end")
    case "t3" _ _: E.Ignore{}
    case "t3_history" _ _: E.Ignore{}
    case "t3_file_actions" _ _: E.Ignore{}
    case "github_history" "github_actions_step" _: github_step(row,ref)
    case "github_history" _ _: E.Ignore{}
    case _ _ _: E.Invalid{}

def native(source: String, +row: W.Value, syntax: W.Value, ref: E.Reference) -> E.Row:
  native_kind(source, W.field(row, "kind"), W.field(row, "method"), row, syntax, ref)

def native_ref(version: Maybe<&2, Nat>, valid: Bool, +ref: E.Reference, +row: W.Value) -> E.Row:
  match version valid ref:
    case Some{1n} True{} E.Reference{_, +source, _, _, _}:
      native(source, W.at(row, "record"), W.at(row, "syntax"), ref)
    case _ _ _: E.Invalid{}

def decode_ref(ref: W.Value, +row: W.Value) -> E.Row:
  match ref:
    case W.NullValue{}: normalized(row)
    case +ref:
      +labels = W.at(ref, "labels")
      +source = W.field(labels, "plow_source")
      +hour = W.field(labels, "plow_hour")
      +timestamp = W.field(ref, "timestampNs")
      +digest = W.field(ref, "lineSha256")
      +ok = Bool.and(W.named(timestamp), W.named(digest))
      native_ref(W.clock(ref, "version"), ok, E.Reference{1n, source, hour, timestamp, digest}, row)

def decode(+row: W.Value) -> E.Row:
  decode_ref(W.at(row, "reference"), row)
